import Foundation
import SwiftUI
import HHTCore
import WatchLink

/// Owns the database and services; views observe `revision` to reload after any change.
@MainActor
final class AppModel: ObservableObject {
    /// One instance per process: shared by the SwiftUI scene and the app delegate (background relaunches).
    static let shared = AppModel()

    let store: TravelStore
    let engine: InferenceEngine
    let edit: EditService
    let collector: LocationCollector
    let motion: MotionSync
    let geocoder: PlaceGeocoder

    @Published private(set) var revision = 0
    @Published var errorMessage: String?
    @Published private(set) var isProcessing = false
    /// Edits waiting for the write handle while an inference run holds it (#138); they are saved when it commits.
    @Published private(set) var queuedWrites = 0
    /// Trips and visits whose question was answered by an edit that is still queued: their prompt is hidden now,
    /// not when the run ends, so the same question is never answered twice.
    @Published private(set) var pendingAnswers: Set<String> = []
    /// A screen a widget tap asked for; the root view consumes it.
    @Published var route: AppRoute?
    private(set) var widgets: WidgetBridge!
    #if os(iOS)
    private(set) var watch: WatchBridge?
    #endif

    static var supportDirectory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HHT", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Visible in the Files app (On My iPhone › TripLibre) because UIFileSharingEnabled is set.
    static var documentsDirectory: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var exportsDirectory: URL { documentsDirectory.appendingPathComponent("Exports", isDirectory: true) }
    static var backupsDirectory: URL { documentsDirectory.appendingPathComponent("Backups", isDirectory: true) }

    /// Launch argument `-hhtUITest YES` (simulator builds only, issue #64): UI tests get a fresh throwaway database
    /// seeded with demo data, and no location collection or backups touch the real one.
    static var isUITest: Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.bool(forKey: "hhtUITest")
        #else
        false
        #endif
    }

    private static var isFirstRunUITest: Bool { isUITest && UserDefaults.standard.bool(forKey: "hhtFirstRun") }

    private static func freshUITestDatabase() -> URL {
        // like the database, one-time hints start over, so each test sees what a new user sees
        UserDefaults.standard.removeObject(forKey: "diaryTipDismissed")
        // `-hhtFirstRun YES` shows the welcome as on a new install. (Passing `-onboarded NO` instead would pin the
        // value in the arguments domain, so finishing the welcome could never close it.)
        if isFirstRunUITest { UserDefaults.standard.removeObject(forKey: "onboarded") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hht-uitest.sqlite")
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        return url
    }

    init() {
        let path = Self.isUITest ? Self.freshUITestDatabase() : Self.supportDirectory.appendingPathComponent("travel.sqlite")
        do {
            store = try TravelStore(path: path.path)
        } catch {
            fatalError("Cannot open database at \(path.path): \(error)")
        }
        engine = InferenceEngine(store: store)
        edit = EditService(store: store)
        collector = LocationCollector(store: store)
        motion = MotionSync(store: store)
        geocoder = PlaceGeocoder(store: store)
        engine.onPlaceCreated = { [weak self] p in
            Task { @MainActor in self?.geocoder.enqueue(p.id) }
        }
        collector.profile = LocationCollector.Profile(rawValue: UserDefaults.standard.string(forKey: "collectorProfile") ?? "") ?? .balanced
        collector.onStationary = { [weak self] in
            Task { @MainActor in await self?.runInference() }
        }
        // keep the diary caught up while the app is awake in the background, so opening it has nothing left to do
        collector.onCatchUp = { [weak self] in
            Task { @MainActor in await self?.runInferenceIfNeeded() }
        }
        store.onDeferredPointFailure = { NSLog("HHT: failed to store queued point: \($0)") }
        widgets = WidgetBridge(model: self)
        observeWrites()
    }

    /// A model over a throwaway database, so the tutorial can open the real Visit, Place and Trip screens on its
    /// sample day (issue #114). Edits made there go to `sampleStore` and nowhere else: this model has no widget
    /// bridge, never launches, never runs inference, and borrows the app's collector and motion sync only because the
    /// screens' type requires them (a second `CLLocationManager` would get the real one's region events).
    init(sampleStore: TravelStore) {
        store = sampleStore
        engine = InferenceEngine(store: sampleStore)
        edit = EditService(store: sampleStore)
        collector = Self.shared.collector
        motion = Self.shared.motion
        geocoder = PlaceGeocoder(store: sampleStore)
        observeWrites()
    }

    private func observeWrites() {
        // delivered on the main queue (the write queue's default callback queue)
        store.writes.onPendingChange = { [weak self] n in MainActor.assumeIsolated { self?.queuedWrites = n } }
    }

    private var launched = false

    /// Safe to call repeatedly (delegate launch, scene appear).
    func launch() {
        guard !launched else { return }
        launched = true
        if !Self.isUITest {
            collector.resumeIfEnabled()
            #if os(iOS)
            watch = WatchBridge(model: self)
            #endif
        }
        #if targetEnvironment(simulator)
        // launch argument `-hhtDemo YES` seeds demo data (simulator builds only)
        if UserDefaults.standard.bool(forKey: "hhtDemo") || Self.isUITest, store.pointCount() == 0 {
            if !Self.isFirstRunUITest { UserDefaults.standard.set(true, forKey: "onboarded") }
            try? DemoData.generate(into: store)
        }
        #endif
        refreshInferenceStatus()
        widgets.schedule()
        Task { await runInferenceIfNeeded() }
        autoBackupIfDue()
    }

    // MARK: - Inference

    /// What a run is doing right now; `syncingMotion` happens before the engine starts.
    enum InferencePhase: Equatable {
        case syncingMotion
        case engine(InferenceEngine.Phase)
    }

    struct InferenceFailure: Equatable {
        var message: String
        var at: Date
    }

    @Published private(set) var phase: InferencePhase?
    @Published private(set) var progress: InferenceEngine.Progress?
    @Published private(set) var runStartedAt: Date?
    /// Another trigger arrived mid-run; it will run once the current one commits.
    @Published private(set) var rerunRequested = false
    /// The last run failed (its transaction rolled back); cleared by the next successful run.
    @Published private(set) var inferenceFailure: InferenceFailure?
    @Published private(set) var lastInferenceAt: Date?
    /// Raw data newer than the diary's last stop that no run has resolved yet.
    @Published private(set) var pendingTail: InferenceEngine.UnresolvedTail?

    /// Sync motion history, then reconstruct visits/trips from new observations.
    /// Triggers that arrive mid-run are coalesced into one more run instead of being dropped.
    func runInference() async {
        rerunRequested = true
        guard !isProcessing else { return }
        await withRun {
            while rerunRequested {
                rerunRequested = false
                if let r = queuedRange {
                    queuedRange = nil
                    await runEngine { try $0.process(from: r.from, to: r.to) }
                } else {
                    await runEngine { try $0.processNew() }
                }
            }
        }
    }

    /// The automatic triggers (launch, coming to the foreground, background wakes) come here: run only when there is
    /// something to resolve, and never queue a second pass behind a run that is already going.
    func runInferenceIfNeeded() async {
        guard !isProcessing, inferenceNeeded else { return }
        await runInference()
    }

    /// A tail that the last run could not resolve may still resolve with time alone (a stop becomes long enough),
    /// so it is retried, but not more than once a minute. Even one or two fixes count: arriving after a drive with GPS
    /// asleep can leave just one fix and the stationary marker, which only become a visit once the stop is 5 min old.
    static let unresolvedRetryInterval: TimeInterval = 60

    private var inferenceNeeded: Bool {
        guard inferenceFailure == nil, let last = engine.lastRunAt else { return true }
        if engine.hasUnseenPoints { return true }
        guard (try? engine.unresolvedTail(minPoints: 1)) != nil else { return false }
        return Date().timeIntervalSince(last) >= Self.unresolvedRetryInterval
    }

    /// Reprocess a range from raw data (user edits are kept). Queued behind a run already in progress.
    func reprocess(from: Date, to: Date) async {
        queuedRange = queuedRange.map { (min($0.from, from), max($0.to, to)) } ?? (from, to)
        await runInference()
    }

    private var queuedRange: (from: Date, to: Date)?

    /// Re-check how much raw data is waiting to be resolved (cheap; safe to call often).
    func refreshInferenceStatus() {
        lastInferenceAt = engine.lastRunAt
        pendingTail = try? engine.unresolvedTail()
    }

    private func withRun(_ body: () async -> Void) async {
        isProcessing = true
        runStartedAt = Date()
        #if os(iOS)
        // most runs now start while the app is in the background; ask for the time to commit before suspension
        let background = BackgroundTime(name: "hht.inference")
        defer { background.end() }
        #endif
        defer {
            isProcessing = false
            runStartedAt = nil
            phase = nil
            progress = nil
            refreshInferenceStatus()
        }
        await body()
    }

    /// Motion sync, then the engine on a background thread so the diary stays usable while it runs.
    private func runEngine(_ work: @escaping (InferenceEngine) throws -> InferenceEngine.Report) async {
        phase = .syncingMotion
        progress = nil
        await motion.sync()
        let engine = self.engine
        engine.onProgress = { p in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isProcessing else { return }
                self.progress = p
                self.phase = .engine(p.phase)
            }
        }
        defer { engine.onProgress = nil }
        do {
            _ = try await Task.detached(priority: .utility) { try work(engine) }.value
            inferenceFailure = nil
        } catch {
            inferenceFailure = InferenceFailure(message: "\(error)", at: Date())
        }
        revision += 1
    }

    // MARK: - Stamps

    /// The stamp just made, for the "Stamped · Undo" confirmation.
    @Published private(set) var lastStamp: Stamp?
    /// The last tap repeated a stamp made seconds earlier, so nothing new was saved.
    @Published private(set) var lastStampRepeated = false

    /// One tap: record that something worth noting happened around here, around now (issue #32).
    /// Saves immediately with whatever fix is at hand (only a coarse location is kept), then lets inference place it.
    /// The Today button and the Stamp widget (`hht://stamp`, issue #47) both come here; a repeat within
    /// `EditService.stampRepeatWindow` shows the stamp already saved instead of adding another.
    func stampNow() {
        let now = Date()
        var fix = latestFix
        if fix == nil, let p = store.lastPoint() { fix = (p.coordinate, p.horizontalAccuracy ?? 100, p.timestamp) }
        let edit = self.edit
        // during a run the stamp is queued (the time and fix are already taken), and confirmed once it is saved
        store.writes.submit({ try edit.stampOnce(at: now, fix: fix?.0, fixAccuracy: fix?.1, fixTime: fix?.2) }) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch result {
                case .success(let r):
                    self.lastStamp = r.stamp
                    self.lastStampRepeated = !r.isNew
                    guard r.isNew else { return }
                case .failure(let error):
                    self.errorMessage = L("Couldn't save the stamp: %@", "\(error)")
                    return
                }
                self.revision += 1
                self.collector.noteStamp()
                Task { await self.reprocess(from: now.addingTimeInterval(-self.engine.config.stampSearchWindow), to: now) }
            }
        }
    }

    /// The newest usable fix the OS has.
    private var latestFix: (Coordinate, Double?, Date)? {
        collector.latestLocation.flatMap { $0.horizontalAccuracy >= 0 ? $0 : nil }
            .map { (Coordinate($0.coordinate.latitude, $0.coordinate.longitude), $0.horizontalAccuracy, $0.timestamp) }
    }

    /// Stamps tapped on the Apple Watch (issue #98), new or resent. `completion` gets the receipt once the database has
    /// committed them, which during an inference run is when the run ends. They show in the diary like any other stamp;
    /// Today's "Stamped · Undo" stays for taps made here.
    func receiveWatchStamps(_ stamps: [WatchStamp], receivedAt: Date, completion: @escaping (StampReceipt) -> Void) {
        #if os(iOS)
        // the app may have been launched in the background just for this
        let background = BackgroundTime(name: "hht.watch")
        #endif
        let edit = self.edit, fix = latestFix
        store.writes.submit({
            var receipt = StampReceipt(), new: [Date] = []
            for s in stamps {
                do {
                    let r = try edit.receiveWatchStamp(id: s.id, at: s.timestamp, timeZone: s.timeZone, receivedAt: receivedAt, fix: fix)
                    receipt.saved.append(s.id)
                    if r.isNew { new.append(s.timestamp) }
                } catch {
                    NSLog("HHT: couldn't save a watch stamp: \(error)")
                    receipt.failed.append(s.id)
                }
            }
            return (receipt, new)
        }) { [weak self] (result: Result<(StampReceipt, [Date]), Error>) in
            MainActor.assumeIsolated {
                #if os(iOS)
                defer { background.end() }
                #endif
                guard case .success(let (receipt, new)) = result else { return completion(StampReceipt(failed: stamps.map(\.id))) }
                completion(receipt)
                guard let self, let first = new.min(), let last = new.max() else { return }
                self.revision += 1
                let window = self.engine.config.stampSearchWindow
                // only a stop that may still be going on needs fresh fixes; an old stamp must not start GPS
                if receivedAt.timeIntervalSince(last) <= window { self.collector.noteStamp() }
                Task { await self.reprocess(from: first.addingTimeInterval(-window), to: min(Date(), last.addingTimeInterval(window))) }
            }
        }
    }

    func undoStamp(_ s: Stamp) {
        if lastStamp?.id == s.id { lastStamp = nil }
        let edit = self.edit, id = s.id
        perform { try edit.deleteStamp(id) }
        Task { await reprocess(from: s.timestamp.addingTimeInterval(-engine.config.stampSearchWindow), to: Date()) }
    }

    func dismissStampConfirmation() { lastStamp = nil }

    // MARK: - Costs (issue #17)

    /// The currency of the last cost entered: most people pay in one currency until they travel.
    var costCurrency: String { UserDefaults.standard.string(forKey: "costCurrency") ?? Expense.defaultCurrency }

    func saveCost(_ e: Expense) {
        let edit = self.edit
        perform(answering: [e.tripID, e.visitID].compactMap { $0 }) { try edit.saveExpense(e) }
        UserDefaults.standard.set(e.currency, forKey: "costCurrency")
    }

    /// Trips and visits the user said not to ask about (newest last, capped): their Today prompt goes away.
    private(set) var skippedCostPrompts: [String] = UserDefaults.standard.stringArray(forKey: "costPromptSkipped") ?? []

    func skipCostPrompt(_ id: String) {
        skippedCostPrompts = Array((skippedCostPrompts + [id]).suffix(300))
        UserDefaults.standard.set(skippedCostPrompts, forKey: "costPromptSkipped")
        revision += 1
    }

    /// Visits whose place the user said not to ask about on Today (newest last, capped, issue #116). Skipping leaves
    /// the place as it was matched, not confirmed: it can still be corrected from the visit.
    private(set) var skippedPlaceReviews: [String] = UserDefaults.standard.stringArray(forKey: "placeReviewSkipped") ?? []

    func skipPlaceReview(_ id: String) {
        skippedPlaceReviews = Array((skippedPlaceReviews + [id]).suffix(300))
        UserDefaults.standard.set(skippedPlaceReviews, forKey: "placeReviewSkipped")
        revision += 1
    }

    /// Run an edit; report errors; refresh views.
    ///
    /// Never blocks the main thread (#138): while an inference run holds the write handle, the edit is queued and
    /// saved, in order, the moment the run commits; views refresh then. When the database is free it runs at once,
    /// as before. `body` may run on the write queue's thread, so it should only touch the store and edit services
    /// and values it captured, not view state. `answering` names the trips/visits whose prompt this edit answers.
    func perform(answering ids: [String] = [], _ body: @escaping () throws -> Void) {
        let ids = Set(ids)
        let ranNow = store.writes.submit(body) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case .failure(let error) = result {
                    self.errorMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
                self.pendingAnswers.subtract(ids)
                self.revision += 1
            }
        }
        // queued: hide the prompts it answers right away (views re-read on the revision bump)
        if !ranNow, !ids.isEmpty {
            pendingAnswers.formUnion(ids)
            revision += 1
        }
    }

    func touch() { revision += 1 }

    // MARK: - Backups

    /// UserDefaults key of the Settings › Data "Daily backup" switch (issue #125). Missing means on, as before.
    static let autoBackupKey = "autoBackup"
    static var autoBackupEnabled: Bool { UserDefaults.standard.object(forKey: autoBackupKey) as? Bool ?? true }

    /// Where the daily snapshots go (issue #125): inside the app, so the Files app can't browse them, and left out of
    /// the iPhone's iCloud/computer backup, which already holds the live database. Copied to Files only on request.
    static var dailySnapshotsDirectory: URL {
        var url = supportDirectory.appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    /// Daily SQLite snapshot into the app's private Snapshots folder (keeps the last 7), unless switched off.
    func autoBackupIfDue() {
        guard !Self.isUITest, Self.autoBackupEnabled else { return }
        let key = "lastAutoBackup"
        let last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400, store.pointCount() > 0 else { return }
        do {
            try snapshot(into: Self.dailySnapshotsDirectory)
            UserDefaults.standard.set(Date(), forKey: key)
        } catch {
            NSLog("HHT: backup failed \(error)")
        }
    }

    /// Settings › Back up database now: a snapshot in Files › TripLibre › Backups (keeps the last 7 there).
    @discardableResult
    func backupNow() throws -> URL { try snapshot(into: Self.backupsDirectory) }

    /// Write a snapshot named by the current time into `dir`, then keep only its newest 7. Never deletes anything else.
    private func snapshot(into dir: URL) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")   // a file name: ASCII digits whatever the app language
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("travel-\(f.string(from: Date())).sqlite")
        try store.backup(to: url)
        for old in Self.snapshots(in: dir).dropFirst(7) { try? FileManager.default.removeItem(at: old) }
        return url
    }

    /// The database snapshots in `dir` (named by `snapshot(into:)`), newest first.
    static func snapshots(in dir: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("travel-") && $0.pathExtension == "sqlite" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static var dailySnapshots: [URL] { snapshots(in: dailySnapshotsDirectory) }
    /// Snapshots in Files › TripLibre › Backups: made by Back up database now, copied there, or daily ones from earlier versions.
    static var filesBackups: [URL] { snapshots(in: backupsDirectory) }

    /// Copy the daily snapshots to Files › TripLibre › Backups, so they can be opened or restored by hand.
    func copyDailySnapshotsToFiles() throws {
        let dir = Self.backupsDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for src in Self.dailySnapshots {
            let dst = dir.appendingPathComponent(src.lastPathComponent)
            if !FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.copyItem(at: src, to: dst) }
        }
    }

    /// Delete every snapshot, daily and in Files (issue #125). Leaves anything else the user put in the Files folder.
    func deleteBackups() throws {
        for url in Self.dailySnapshots + Self.filesBackups { try FileManager.default.removeItem(at: url) }
    }
}

#if os(iOS)
/// A UIKit background-task assertion that ends itself on expiry.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

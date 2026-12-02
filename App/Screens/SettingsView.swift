import SwiftUI
import UniformTypeIdentifiers
import HHTCore
#if os(iOS)
import UIKit
#endif

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var collector = AppModel.shared.collector
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reverseGeocoding") private var reverseGeocoding = false
    @AppStorage("collectorProfile") private var profile = LocationCollector.Profile.balanced.rawValue
    @AppStorage("units") private var units = ""
    @AppStorage("agentEnabled") private var agentEnabled = false
    @AppStorage("placeRecallRadius") private var recallRadius = PlaceRecall.defaultRadius
    @AppStorage(AppModel.autoBackupKey) private var autoBackup = true

    @State private var counts: [String: Int] = [:]
    @State private var exportRange = 0          // 0 all, 1 last 30 days
    @State private var includeRaw = true
    @State private var exportedFiles: [URL] = []
    @State private var exportFolder: URL?
    @State private var busy = false
    @State private var importKind: ImportKind?
    @State private var message: String?
    @State private var confirmErase = false
    @State private var confirmErase2 = false
    @State private var confirmDeleteBackups = false
    @State private var dailySnapshotCount = 0
    @State private var filesBackupCount = 0
    @State private var confirmAirports = false
    @State private var airportCount = 0
    /// Applied when Settings closes, so the sheet isn't torn down mid-choice by the UI rebuilding in the new language.
    @State private var language = Lang.selected
    @State private var showTutorial = false
    @State private var showTrackingHelp = false

    enum ImportKind: String, Identifiable { case trips, flights, gpx; var id: String { rawValue } }

    var body: some View {
        Form {
            languageSection
            helpSection
            collectionSection
            privacySection
            exportSection
            importSection
            maintenanceSection
            Section {
                Picker("Units", selection: $units) {
                    Text("System").tag(""); Text("Metric").tag("metric"); Text("Imperial").tag("imperial")
                }
                Picker("Saved places nearby", selection: $recallRadius) {
                    ForEach(PlaceRecall.radiusChoices, id: \.self) { r in Text(Fmt.distance(r)).tag(r) }
                }
            } header: { Text("Display").toonSectionText() } footer: {
                Text("How far from a stop to look for places you saved when you review it. Searched on this iPhone only.")
                    .toonSectionText()
            }
            Section {
                Toggle("Diary agent", isOn: $agentEnabled)
            } header: { Text("Experimental").toonSectionText() } footer: {
                Text("Adds an Agent tab that recaps your day, asks about stops it can't explain, suggests mode fixes and answers simple questions. It runs on this iPhone with fixed rules: no AI model, nothing is sent anywhere. Off by default. It understands and answers in English only.")
                    .toonSectionText()
            }
            aboutSection
        }
        .toonBackground()
        .navigationTitle("Settings")
        .inlineTitle()
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.confirmTint() } }
        .onDisappear { if language != Lang.selected { Lang.apply(language) } }
        .task(id: model.revision) {
            counts = model.store.counts()
            airportCount = Importer(store: model.store).airportCount()
        }
        .fileImporter(isPresented: Binding(get: { importKind != nil }, set: { if !$0 { importKind = nil } }),
                      allowedContentTypes: importKind == .gpx ? [UTType(filenameExtension: "gpx") ?? .xml, .xml] : [.commaSeparatedText, .plainText]) { result in
            let kind = importKind
            importKind = nil
            if case .success(let url) = result, let kind { runImport(kind, url) }
        }
        .alert("Done", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
        .fullScreenCover(isPresented: $showTutorial) { TutorialView { showTutorial = false } }
        .sheet(isPresented: $showTrackingHelp) { TrackingHelpView() }
    }

    // MARK: sections

    /// The sample-day tutorial again, and tracking's limits in the app rather than only in the docs (issue #114).
    private var helpSection: some View {
        Section {
            Button { showTutorial = true } label: { Label("Replay tutorial", systemImage: "play.circle") }
                .accessibilityIdentifier("replayTutorial")
            Button { showTrackingHelp = true } label: { Label("How tracking works", systemImage: "questionmark.circle") }
        } header: { Text("Help").toonSectionText() } footer: {
            Text("The tutorial uses a sample day. Nothing in it is saved, counted or exported.").toonSectionText()
        }
    }

    private var languageSection: some View {
        Section {
            Picker("Language", selection: $language) {
                ForEach(AppLanguage.allCases) { lang in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: lang.nativeName)
                        if let name = lang.localizedName, name != lang.nativeName {
                            Text(verbatim: name).font(.caption).foregroundStyle(Toon.muted)
                        }
                    }
                    .tag(lang)
                }
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("languagePicker")
        } header: { Text("Language").toonSectionText() } footer: {
            if language != Lang.selected {
                Text("TripLibre switches to the new language when you close Settings. Location permission prompts follow after the next launch.")
                    .toonSectionText()
            } else if language == .system {
                Text("System default follows your iPhone's language list. Exports and data codes stay in English so analysis scripts keep working.")
                    .toonSectionText()
            }
        }
    }

    private var collectionSection: some View {
        Section {
            Toggle("Record location", isOn: Binding(
                get: { collector.mode != .off },
                set: { $0 ? collector.start() : collector.stop() }))
            LabeledContent("Permission", value: L(collector.authorizationLabel))
            LabeledContent("Collector state", value: L(collector.mode.rawValue))
            if let f = collector.lastFix { LabeledContent("Last fix", value: Fmt.dateTime(f)) }
            LabeledContent("Motion activity", value: MotionSync.isAvailable ? L("available") : L("unavailable"))
            Picker("Accuracy", selection: $profile) {
                ForEach(LocationCollector.Profile.allCases) { p in Text(LocalizedStringKey(p.label)).tag(p.rawValue) }
            }
            .onChange(of: profile) { _, v in collector.profile = LocationCollector.Profile(rawValue: v) ?? .balanced }
            #if os(iOS)
            if collector.authorization != .authorizedAlways {
                Button("Open iOS Settings to allow “Always”") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            #endif
        } header: { Text("Collection").toonSectionText() } footer: {
            Text("GPS runs only while you're moving. When you stop for ~3 min it switches off and a geofence, iOS visit detection and significant-change monitoring wake the app when you leave — even after it was closed.")
                .toonSectionText()
        }
    }

    private var privacySection: some View {
        Section {
            Toggle("Look up addresses (Apple)", isOn: $reverseGeocoding)
                .onChange(of: reverseGeocoding) { _, on in if on { model.geocoder.backfill() } }
        } header: { Text("Privacy").toonSectionText() } footer: {
            Text("Everything is stored only on this iPhone. Address lookup is the only feature that sends coordinates anywhere (to Apple's geocoder, one place at a time) and is off by default. Map tiles are loaded from Apple Maps.")
                .toonSectionText()
        }
    }

    private var exportSection: some View {
        Section {
            Picker("Range", selection: $exportRange) { Text("Everything").tag(0); Text("Last 30 days").tag(1) }
            Toggle("Include raw GPS points", isOn: $includeRaw)
            Button {
                export()
            } label: {
                HStack { Label("Create export", systemImage: "square.and.arrow.up.on.square"); if busy { Spacer(); ProgressView() } }
            }
            .disabled(busy)
            if !exportedFiles.isEmpty {
                ShareLink(items: exportedFiles) { Label("Share \(exportedFiles.count) files…", systemImage: "square.and.arrow.up") }
                if let folder = exportFolder {
                    Text("Also saved in Files › On My iPhone › TripLibre › Exports › \(folder.lastPathComponent)").font(.caption).foregroundStyle(Toon.muted)
                }
            }
        } header: { Text("Export for analysis").toonSectionText() } footer: {
            Text("CSV (trips, segments, visits, places, flights…), full JSON, GeoJSON and a SQLite snapshot. Stable IDs join across tables. See analysis/ in the repo for Python helpers.")
                .toonSectionText()
        }
    }

    private var importSection: some View {
        Section {
            Button { importKind = .trips } label: { Label("Import past trips (CSV)", systemImage: "tablecells") }
            Button { importKind = .flights } label: { Label("Import flights (CSV)", systemImage: "airplane") }
            Button { importKind = .gpx } label: { Label("Import GPX track", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            if airportCount > 0 {
                LabeledContent("Airport list", value: L("%lld airports", airportCount))
            } else {
                Button { confirmAirports = true } label: { Label("Download airport list (OurAirports)", systemImage: "arrow.down.circle") }
            }
        } header: { Text("Import").toonSectionText() } footer: {
            Text("Trips CSV: date,start_time,end_time,origin,destination,mode,distance_km,purpose,notes. Flights CSV: date,origin,destination,airline,flight_number,… Formats are in docs/import-formats.md.")
                .toonSectionText()
        }
        .confirmationDialog("Download ~12 MB public-domain airport list from ourairports.com?", isPresented: $confirmAirports, titleVisibility: .visible) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
            Button("Download") { downloadAirports() }
        } message: { Text("Only the list is downloaded; nothing about you is sent.") }
    }

    private var maintenanceSection: some View {
        Section {
            Button("Rebuild last 7 days from raw data") {
                Task { await model.reprocess(from: Date().addingTimeInterval(-7 * 86_400), to: Date()); message = rebuildMessage }
            }
            Button("Rebuild everything from raw data") {
                Task { await model.reprocess(from: .distantPast, to: Date()); message = rebuildMessage }
            }
            Toggle("Daily backup", isOn: $autoBackup)
            Button("Back up database now") {
                do { let u = try model.backupNow(); message = L("Saved %@ in Files › TripLibre › Backups", u.lastPathComponent) } catch { message = "\(error)" }
                countBackups()
            }
            if dailySnapshotCount > 0 {
                Button("Copy daily snapshots to Files") {
                    do { try model.copyDailySnapshotsToFiles(); message = L("Copied to Files › TripLibre › Backups") } catch { message = "\(error)" }
                    countBackups()
                }
            }
            if dailySnapshotCount + filesBackupCount > 0 {
                Button("Delete backups…", role: .destructive) { confirmDeleteBackups = true }
                .confirmationDialog("Delete all backups?", isPresented: $confirmDeleteBackups, titleVisibility: .visible) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
                    Button("Delete backups", role: .destructive) {
                        do { try model.deleteBackups(); message = L("Backups deleted") } catch { message = "\(error)" }
                        countBackups()
                    }
                } message: { Text("Every database snapshot, the daily ones kept inside the app and those in Files › TripLibre › Backups, will be permanently deleted. Your history in the app is not touched.") }
            }
            #if targetEnvironment(simulator)
            Button("Load demo data (simulator only)") {
                model.perform { try DemoData.generate(into: model.store) }
                Task { await model.reprocess(from: .distantPast, to: Date()) }
            }
            #endif
            Button("Erase all data…", role: .destructive) { confirmErase = true }
        } header: { Text("Data").toonSectionText() } footer: {
            Text("Rebuilding re-runs detection on raw points; anything you corrected, confirmed, deleted or created stays as it is. With daily backup on, a database snapshot is kept inside the app each day (last 7), out of reach of the Files app, in case an update or a mistake damages your history. Back up database now and Copy daily snapshots to Files put copies in Files › TripLibre › Backups, where anyone who can open Files on this iPhone can read them.")
                .toonSectionText()
        }
        .onAppear { countBackups() }
        .confirmationDialog("Erase everything?", isPresented: $confirmErase, titleVisibility: .visible) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
            Button("Erase all location history", role: .destructive) { confirmErase2 = true }
        } message: { Text("Raw points, visits, trips, places, flights and edits will be permanently deleted from this iPhone. Backups are not touched; remove them with Delete backups.") }
        .alert("Really erase?", isPresented: $confirmErase2) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
            Button("Erase", role: .destructive) { model.perform { try model.store.eraseAll() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func countBackups() {
        dailySnapshotCount = AppModel.dailySnapshots.count
        filesBackupCount = AppModel.filesBackups.count
    }

    private var aboutSection: some View {
        Section {
            ForEach(["raw_location_points", "motion_activities", "visits", "trips", "trip_segments", "places", "flights", "audit_log"], id: \.self) { k in
                LabeledContent(k, value: "\(counts[k] ?? 0)")
            }
            LabeledContent("Schema version", value: model.store.schemaVersion.formatted())
            LabeledContent("Last diary update") {
                if model.isProcessing { Text("Running now…") }
                else if let d = model.lastInferenceAt { Text(d, format: .relative(presentation: .named)) }
                else { Text("Never") }
            }
            LabeledContent("Stay radius / min dwell", value: Fmt.distance(model.engine.config.stayRadius) + " / " + Fmt.duration(model.engine.config.minStayDuration))
        } header: { Text("Database").toonSectionText() }
    }

    // MARK: actions

    private var rebuildMessage: String {
        if model.isProcessing { return L("Queued; it runs as soon as the update in progress finishes.") }
        if let f = model.inferenceFailure { return L("Rebuild failed: %@", f.message) }
        return L("Rebuilt. Your edits were kept.")
    }

    private func export() {
        busy = true
        defer { busy = false }
        do {
            var opts = Exporter.Options(range: exportRange == 1 ? .lastDays(30) : nil)
            opts.includeRawPoints = includeRaw
            let folder = try Exporter(store: model.store).exportBundle(to: AppModel.exportsDirectory, options: opts)
            exportFolder = folder
            exportedFiles = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            model.errorMessage = L("Export failed: %@", "\(error)")
        }
    }

    private func runImport(_ kind: ImportKind, _ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let imp = Importer(store: model.store)
        do {
            switch kind {
            case .trips, .flights:
                let text = try String(contentsOf: url, encoding: .utf8)
                let r = kind == .trips ? try imp.importTrips(csv: text) : try imp.importFlights(csv: text)
                message = L("Imported %lld, skipped %lld.", r.imported, r.skipped) + (r.messages.isEmpty ? "" : "\n" + r.messages.prefix(5).joined(separator: "\n"))
                model.touch()
            case .gpx:
                let r = try imp.importGPX(Data(contentsOf: url))
                if let s = r.start, let e = r.end {
                    Task { await model.reprocess(from: s, to: e) }
                }
                message = L("Imported %lld GPS points; visits and trips are being reconstructed.", r.count)
            }
        } catch {
            model.errorMessage = L("Import failed: %@", "\(error)")
        }
    }

    private func downloadAirports() {
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: Importer.ourAirportsURL)
                let n = try Importer(store: model.store).importAirports(csv: String(decoding: data, as: UTF8.self))
                airportCount = n
                message = L("Loaded %lld airports.", n)
            } catch {
                model.errorMessage = L("Download failed: %@", error.localizedDescription)
            }
        }
    }
}

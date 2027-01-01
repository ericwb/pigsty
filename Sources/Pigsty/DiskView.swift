import PigCore
import SwiftUI

struct DiskView: View {
    @Bindable var model: DiskModel
    @Binding var showsMessages: Bool
    @State private var hasFullDiskAccess = true

    var body: some View {
        VStack(spacing: 0) {
            DiskHeader(model: model)
            Divider()
            options
            Divider()
            if model.scan != nil { table } else { placeholder }
            Divider()
            footer
        }
        .toolbar {
            ToolbarItemGroup {
                Menu("Location", systemImage: "folder") {
                    Button("Home Folder") { model.open(model.home) }
                    Button("Whole Disk") { model.open("/") }
                    if let parent = model.parent { Button("Enclosing Folder") { model.open(parent) } }
                    Divider()
                    Button("Choose Folder…") { model.chooseFolder() }
                }
                .help("Choose where to look")
                Button(model.isScanning ? "Stop" : "Scan", systemImage: model.isScanning ? "stop.fill" : "arrow.clockwise") {
                    model.toggleScan()
                }
                .help(model.isScanning ? "Stop scanning" : "Scan \(displayPath(model.root))")
            }
        }
        .onAppear { hasFullDiskAccess = DiskModel.hasFullDiskAccess }
        .alert("Couldn't scan", isPresented: isPresent($model.error), presenting: model.error) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    private var options: some View {
        HStack(spacing: 14) {
            DiskSectionPicker(model: model, showsMessages: $showsMessages)
            if model.ranking == .folders {
                Picker("Levels", selection: $model.depth) {
                    ForEach(1...3, id: \.self) { Text("\($0)") }
                }
                .fixedSize()
                .help("How many levels below the scanned folder to rank")
            }
            Spacer()
            TextField("Name contains", text: $model.filter)
                .textFieldStyle(.roundedBorder).frame(width: 160)
                .onSubmit { model.start() }
                .help("Only count files whose name contains this. Press Return to scan.")
            Menu("Options") {
                Toggle("Stay on This Volume", isOn: $model.staysOnVolume)
                Toggle("Measure File Length", isOn: $model.apparentSize)
            }
            .fixedSize()
            .help("File length counts the full size of sparse files, such as VM disks, instead of the space they take up")
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var placeholder: some View {
        VStack(spacing: 14) {
            Spacer()
            if model.isScanning {
                ProgressView()
                Text("\(model.progress.files.formatted()) files, \(Format.disk(model.progress.bytes))")
                    .font(.title3).monospacedDigit()
                Button("Stop") { model.stop() }
            } else {
                Text("🐷").font(.system(size: 56)).accessibilityHidden(true)
                Text("Find the files hogging your disk").font(.title2)
                Button("Scan \(displayPath(model.root))") { model.start() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                if !hasFullDiskAccess {
                    Text("macOS may ask about each protected folder. Give Pigsty Full Disk Access to scan everything without being asked.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                    Button("Open Privacy Settings") { DiskModel.openFullDiskAccessSettings() }.buttonStyle(.link)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var table: some View {
        let folders = model.ranking == .folders
        let whole = model.volume?.total ?? model.scan?.bytes ?? 0
        let biggest = max(model.hits.lazy.map(\.size).max() ?? 1, 1)
        let now = Int(Date.now.timeIntervalSince1970)
        return Table(model.hits, selection: $model.selection, sortOrder: $model.sort) {
            TableColumn("Size", value: \.size) { hit in
                Text(Format.disk(hit.size)).fontWeight(.medium).monospacedDigit()
            }
            .width(min: 70, ideal: 80).alignment(.trailing)
            TableColumn("") { (hit: DiskHit) in
                Bar(fraction: fraction(hit.size, of: biggest)).frame(height: 7)
            }
            .width(min: 50, ideal: 100)
            TableColumn("% of Disk") { (hit: DiskHit) in
                Text(Format.percent(fraction(hit.size, of: whole))).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 55, ideal: 65).alignment(.trailing)
            if folders {
                TableColumn("Files", value: \.files) { Text($0.files, format: .number).monospacedDigit() }
                    .width(min: 55, ideal: 70).alignment(.trailing)
            } else {
                TableColumn("Age", sortUsing: KeyPathComparator(\DiskHit.age)) { (hit: DiskHit) in
                    let modified = hit.modified ?? 0
                    Text(age(of: modified, now: now)).monospacedDigit()
                        .help("Modified \(Date(timeIntervalSince1970: Double(modified)).formatted(date: .long, time: .shortened))")
                }
                .width(min: 40, ideal: 50).alignment(.trailing)
            }
            TableColumn("Path", value: \.path, comparator: .localizedStandard) { hit in
                PigLabel(icon: Icons.file(hit.path), name: label(hit),
                         snouts: Snouts.disk(fraction(hit.size, of: whole)))
                    .help(hit.path)
            }
            .width(min: 200, ideal: 520)
        }
        .fixedRowHeights()
        .contextMenu(forSelectionType: DiskHit.ID.self) { paths in
            if !paths.isEmpty {
                let sorted = paths.sorted()
                if folders, let path = sorted.first, sorted.count == 1, path != model.scan?.root {
                    Button("Scan This Folder") { model.open(path) }
                }
                Button("Show in Finder") { revealInFinder(sorted) }
                Button("Copy Path") { copyToPasteboard(sorted) }
            }
        } primaryAction: { paths in
            if folders, let path = paths.first, paths.count == 1, path != model.scan?.root {
                model.open(path)
            } else {
                revealInFinder(paths.sorted())
            }
        }
        .overlay {
            if model.hits.isEmpty {
                if model.scannedFilter.isEmpty {
                    ContentUnavailableView("Nothing here", systemImage: "folder")
                } else {
                    ContentUnavailableView.search(text: model.scannedFilter)
                }
            }
        }
    }

    private func label(_ hit: DiskHit) -> String {
        let path = displayPath(hit.path, home: model.home)
        return model.ranking == .folders && hit.depth == 0 ? "\(path) (files directly here)" : path
    }

    private var footer: some View {
        HStack {
            Text(displayPath(model.root, home: model.home)).truncationMode(.middle).lineLimit(1)
            if model.scan != nil {
                Text("scanned in \(model.took, format: .number.precision(.fractionLength(1)))s")
            }
            Spacer()
            if let n = model.scan?.unreadable, n > 0 {
                Text("^[\(n) folder](inflect: true) couldn't be read")
                if !hasFullDiskAccess {
                    Button("Allow Full Disk Access…") { DiskModel.openFullDiskAccessSettings() }.buttonStyle(.link)
                }
            }
        }
        .footerStyle()
    }
}

/// How full the disk is, and what the last scan covered.
struct DiskHeader: View {
    let model: DiskModel

    var body: some View {
        if let volume = model.volume {
            let used = fraction(volume.used, of: volume.total)
            CapacityHeader(
                title: "disk used", used: Format.disk(volume.used), total: Format.disk(volume.total),
                fraction: used, heat: .disk(used),
                details: [("Free", Format.disk(volume.available))]
                    + (model.scan.map { [("Scanned", "\($0.files.formatted()) files, \(Format.disk($0.bytes))")] } ?? []))
        }
    }
}

/// Files, Folders or Messages.
struct DiskSectionPicker: View {
    let model: DiskModel
    @Binding var showsMessages: Bool

    var body: some View {
        // Nil stands for Messages.
        let section = Binding<DiskModel.Ranking?> { showsMessages ? nil : model.ranking } set: { new in
            if let new { model.ranking = new }
            showsMessages = new == nil
        }
        Picker("Show", selection: section) {
            ForEach(DiskModel.Ranking.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            Text("Messages").tag(DiskModel.Ranking?.none)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

private extension DiskHit {
    /// Sorts oldest first when descending, matching what the column shows.
    var age: Int { -(modified ?? 0) }
}

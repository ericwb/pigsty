import PigCore
import SwiftUI

struct MemoryView: View {
    @Bindable var model: MemoryModel

    var body: some View {
        let memory = model.snapshot.memory
        let used = fraction(memory.used, of: memory.total)
        VStack(spacing: 0) {
            CapacityHeader(
                title: "memory used", used: Format.memory(memory.used), total: Format.memory(memory.total),
                fraction: used, heat: .memory(used),
                details: [("Free", Format.memory(memory.free)), ("Cached", Format.memory(memory.cached))]
                    + (memory.swapTotal > 0
                        ? [("Swap", "\(Format.memory(memory.swapUsed)) of \(Format.memory(memory.swapTotal))")] : []))
            Divider()
            table
            Divider()
            footer
        }
        .overlay { if !model.hasSampled { ProgressView() } }
        .searchable(text: $model.filter, prompt: "Filter by name")
        .toolbar {
            ToolbarItemGroup {
                Toggle("Group by App", systemImage: "square.stack.3d.up", isOn: $model.grouped)
                    .help("Count an app and all its helpers as one")
                Toggle("My Processes Only", systemImage: "person", isOn: $model.mineOnly)
                    .help("Show only your own processes")
                Menu("Quit", systemImage: "xmark.octagon") {
                    Button("Quit…") { model.ask(model.selection, force: false) }
                    Button("Force Quit…") { model.ask(model.selection, force: true) }
                }
                .disabled(model.selection.isEmpty)
                .help("Quit what's selected")
            }
        }
        .task { await model.run() }
        .alert(model.request?.title ?? "", isPresented: isPresent($model.request), presenting: model.request) { request in
            Button(request.force ? "Force Quit" : "Quit", role: .destructive) { model.perform(request) }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        .alert("Some processes are still running", isPresented: isPresent($model.failure), presenting: model.failure) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    private var table: some View {
        let total = model.snapshot.memory.total
        let biggest = max(model.pigs.lazy.map(\.resident).max() ?? 1, 1)
        return Table(model.pigs, selection: $model.selection, sortOrder: $model.sort) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { pig in
                PigLabel(icon: Icons.file(pig.appPath ?? pig.members[0].path), name: pig.name,
                         snouts: Snouts.memory(fraction(pig.resident, of: total)))
                    .help(pig.members[0].path ?? pig.name)
            }
            .width(min: 180, ideal: 300)
            TableColumn("Memory", value: \.resident) { pig in
                Text(Format.memory(pig.resident)).fontWeight(.medium).monospacedDigit()
            }
            .width(min: 70, ideal: 80).alignment(.trailing)
            TableColumn("") { (pig: Pig) in
                Bar(fraction: fraction(pig.resident, of: biggest)).frame(height: 7)
            }
            .width(min: 60, ideal: 140)
            TableColumn("% of RAM") { (pig: Pig) in
                Text(Format.percent(fraction(pig.resident, of: total))).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 55, ideal: 65).alignment(.trailing)
            TableColumn("CPU %", value: \.cpu) { pig in
                Text(pig.cpu, format: .number.precision(.fractionLength(1))).monospacedDigit()
            }
            .width(min: 45, ideal: 55).alignment(.trailing)
            if model.grouped {
                TableColumn("Processes", value: \.count) { Text($0.count, format: .number).monospacedDigit() }
                    .width(min: 60, ideal: 70).alignment(.trailing)
            } else {
                TableColumn("PID", value: \.pid) { Text(String($0.pid)).monospacedDigit() }
                    .width(min: 60, ideal: 70).alignment(.trailing)
            }
            TableColumn("User", value: \.user) { Text($0.user).foregroundStyle(.secondary) }
                .width(min: 60, ideal: 90)
        }
        .fixedRowHeights()
        .contextMenu(forSelectionType: Pig.ID.self) { ids in
            if !ids.isEmpty {
                let chosen = model.pigs.filter { ids.contains($0.id) }
                Button("Quit…") { model.ask(ids, force: false) }
                Button("Force Quit…") { model.ask(ids, force: true) }
                Divider()
                Button("Show in Finder") { revealInFinder(chosen.compactMap { $0.appPath ?? $0.members[0].path }) }
                    .disabled(chosen.allSatisfy { $0.appPath == nil && $0.members[0].path == nil })
                Button("Copy PID") { copyToPasteboard(chosen.flatMap(\.members).map { String($0.pid) }) }
            }
        }
        .overlay {
            if model.hasSampled, model.pigs.isEmpty { ContentUnavailableView.search(text: model.filter) }
        }
    }

    private var footer: some View {
        HStack {
            Text("\(model.pigs.count) \(model.grouped ? "apps" : "processes")")
            if model.paused { Label("Paused", systemImage: "pause.fill") }
            Spacer()
            if model.snapshot.hidden > 0, !model.mineOnly {
                Text("\(model.snapshot.hidden) system processes hidden")
                    .help("macOS doesn't let ordinary users read other users' processes. To see them all, run “sudo mempig” in Terminal.")
            }
        }
        .footerStyle()
    }
}

extension View {
    func footerStyle() -> some View {
        font(.callout).foregroundStyle(.secondary).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 6)
    }
}

/// True while an optional has a value; setting false clears it.
@MainActor func isPresent<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
}

import PigCore
import SwiftUI

/// The Memory and CPU views: the same processes, ranked by one or the other.
struct ProcessView: View {
    @Bindable var model: ProcessModel
    let metric: ProcessModel.Metric

    var body: some View {
        VStack(spacing: 0) {
            switch metric {
            case .memory: memoryHeader
            case .cpu: cpuHeader
            }
            Divider()
            table
            Divider()
            footer
        }
        .onAppear { model.metric = metric }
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

    private var memoryHeader: some View {
        let memory = model.snapshot.memory
        let used = fraction(memory.used, of: memory.total)
        return CapacityHeader(
            title: "memory used", used: Format.memory(memory.used), total: Format.memory(memory.total),
            fraction: used, heat: .memory(used),
            details: [("Free", Format.memory(memory.free)), ("Cached", Format.memory(memory.cached))]
                + (memory.swapTotal > 0
                    ? [("Swap", "\(Format.memory(memory.swapUsed)) of \(Format.memory(memory.swapTotal))")] : []))
    }

    private var cpuHeader: some View {
        let cpu = model.snapshot.cpu, total = cpu.total
        let oneDigit = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return VStack(spacing: 0) {
            CapacityHeader(
                title: "CPU used", used: (total.busy * Double(cpu.cores.count)).formatted(oneDigit),
                total: "\(cpu.cores.count) cores", fraction: total.busy, heat: .cpu(total.busy),
                details: [("User", Format.percent(total.user, digits: 0)), ("System", Format.percent(total.system, digits: 0))]
                    + (cpu.loadAverage.isEmpty ? [] : [("Load", cpu.loadAverage.map { $0.formatted(oneDigit) }.joined(separator: "  "))]))
            CoreStrip(cores: cpu.cores).padding(.horizontal, 20).padding(.bottom, 14)
        }
    }

    private typealias Order = KeyPathComparator<Pig>

    @ViewBuilder private var table: some View {
        switch metric {
        case .memory:
            let total = model.snapshot.memory.total
            let biggest = max(model.pigs.lazy.map(\.resident).max() ?? 1, 1)
            decorated(Table(model.pigs, selection: $model.selection, sortOrder: $model.sort) {
                nameColumn { Snouts.memory(fraction($0.resident, of: total)) }
                memoryColumn(bold: true)
                barColumn { fraction($0.resident, of: biggest) }
                TableColumn("% of RAM") { (pig: Pig) in
                    Text(Format.percent(fraction(pig.resident, of: total))).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 55, ideal: 65).alignment(.trailing)
                cpuColumn(bold: false)
                ownerColumns
            })
        case .cpu:
            let biggest = max(model.pigs.lazy.map(\.cpu).max() ?? 1, 1)
            decorated(Table(model.pigs, selection: $model.selection, sortOrder: $model.sort) {
                nameColumn { Snouts.cpu($0.cpu) }
                cpuColumn(bold: true)
                barColumn { $0.cpu / biggest }
                TableColumn("CPU Time", value: \.cpuTime) { (pig: Pig) in
                    Text(cpuTime(pig.cpuTime)).monospacedDigit()
                }
                .width(min: 60, ideal: 70).alignment(.trailing)
                memoryColumn(bold: false)
                ownerColumns
            })
        }
    }

    private func nameColumn(snouts: @escaping (Pig) -> Int) -> some TableColumnContent<Pig, Order> {
        TableColumn("Name", value: \Pig.name, comparator: .localizedStandard) { pig in
            PigLabel(icon: Icons.file(pig.appPath ?? pig.members[0].path), name: pig.name, snouts: snouts(pig))
                .help(pig.members[0].path ?? pig.name)
        }
        .width(min: 180, ideal: 300)
    }

    private func memoryColumn(bold: Bool) -> some TableColumnContent<Pig, Order> {
        TableColumn("Memory", value: \Pig.resident) { pig in
            Text(Format.memory(pig.resident)).fontWeight(bold ? .medium : .regular).monospacedDigit()
        }
        .width(min: 70, ideal: 80).alignment(.trailing)
    }

    private func cpuColumn(bold: Bool) -> some TableColumnContent<Pig, Order> {
        TableColumn("CPU %", value: \Pig.cpu) { pig in
            Text(pig.cpu, format: .number.precision(.fractionLength(1)))
                .fontWeight(bold ? .medium : .regular).monospacedDigit()
                .help("100% is one whole core")
        }
        .width(min: 50, ideal: 60).alignment(.trailing)
    }

    private func barColumn(_ share: @escaping (Pig) -> Double) -> some TableColumnContent<Pig, Never> {
        TableColumn("") { (pig: Pig) in Bar(fraction: share(pig)).frame(height: 7) }
            .width(min: 60, ideal: 140)
    }

    @TableColumnBuilder<Pig, Order> private var ownerColumns: some TableColumnContent<Pig, Order> {
        if model.grouped {
            TableColumn("Processes", value: \Pig.count) { Text($0.count, format: .number).monospacedDigit() }
                .width(min: 60, ideal: 70).alignment(.trailing)
        } else {
            TableColumn("PID", value: \Pig.pid) { Text(String($0.pid)).monospacedDigit() }
                .width(min: 60, ideal: 70).alignment(.trailing)
        }
        TableColumn("User", value: \Pig.user) { Text($0.user).foregroundStyle(.secondary) }
            .width(min: 60, ideal: 90)
    }

    private func decorated(_ table: some View) -> some View {
        table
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
                Text("\(model.snapshot.hidden) system processes hidden"
                    + (metric == .cpu ? ", using about \(Format.cpu(model.snapshot.hiddenCPU)) of a core" : ""))
                    .help("macOS doesn't let ordinary users read other users' processes. To see them all, run “sudo \(metric == .cpu ? "cpupig" : "mempig")” in Terminal.")
            }
        }
        .footerStyle()
    }
}

/// A small upright bar for each core.
private struct CoreStrip: View {
    let cores: [CoreLoad]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(cores.enumerated()), id: \.offset) { i, core in
                Rectangle().fill(.quaternary)
                    .overlay(alignment: .bottom) {
                        GeometryReader { g in
                            Rectangle().fill(Heat.cpu(core.busy).color.gradient)
                                .frame(height: g.size.height * min(max(core.busy, 0), 1))
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 3))
                    .help("Core \(i + 1): \(Format.percent(core.busy, digits: 0))")
                    .accessibilityElement()
                    .accessibilityLabel("Core \(i + 1)")
                    .accessibilityValue(Format.percent(core.busy, digits: 0))
            }
        }
        .frame(height: 28)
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

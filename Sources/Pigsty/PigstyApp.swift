import SwiftUI

enum Pen: String, CaseIterable {
    case memory = "Memory", disk = "Disk"
    var symbol: String { self == .memory ? "memorychip" : "internaldrive" }
}

@main
struct PigstyApp: App {
    @State private var memory = MemoryModel()
    @State private var disk = DiskModel()
    @AppStorage("pen") private var pen = Pen.memory

    var body: some Scene {
        Window("Pigsty", id: "main") {
            Group {
                switch pen {
                case .memory: MemoryView(model: memory)
                case .disk: DiskView(model: disk)
                }
            }
            .frame(minWidth: 760, minHeight: 460)
            .background(WindowFrameSaver(name: "mainWindowFrame"))
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $pen) {
                        ForEach(Pen.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.titleAndIcon)
                }
            }
        }
        .defaultSize(width: 980, height: 680)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Folder…") {
                    pen = .disk
                    disk.chooseFolder()
                }
                .keyboardShortcut("o")
            }
            CommandGroup(before: .sidebar) {
                Button("Memory") { pen = .memory }.keyboardShortcut("1")
                Button("Disk") { pen = .disk }.keyboardShortcut("2")
                Divider()
                switch pen {
                case .memory:
                    Toggle("Pause Updates", isOn: $memory.paused).keyboardShortcut("p", modifiers: [.command, .shift])
                case .disk:
                    Button(disk.isScanning ? "Stop Scan" : "Scan") { disk.toggleScan() }.keyboardShortcut("r")
                }
                Divider()
            }
        }
    }
}

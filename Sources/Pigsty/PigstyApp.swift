import SwiftUI

enum Pen: String, CaseIterable {
    case cpu = "CPU", memory = "Memory", disk = "Disk"
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        }
    }
}

@main
struct PigstyApp: App {
    @State private var processes = ProcessModel()
    @State private var disk = DiskModel()
    @State private var messages = MessagesModel()
    @AppStorage("pen") private var pen = Pen.cpu
    @AppStorage("diskShowsMessages") private var showsMessages = false

    var body: some Scene {
        Window("Pigsty", id: "main") {
            Group {
                switch pen {
                // Separate branches, so each gets a table of its own.
                case .cpu: ProcessView(model: processes, metric: .cpu)
                case .memory: ProcessView(model: processes, metric: .memory)
                case .disk:
                    if showsMessages {
                        MessagesView(model: messages, disk: disk, showsMessages: $showsMessages)
                    } else {
                        DiskView(model: disk, showsMessages: $showsMessages)
                    }
                }
            }
            .frame(minWidth: 840, minHeight: 460)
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
                    showsMessages = false
                    disk.chooseFolder()
                }
                .keyboardShortcut("o")
            }
            CommandGroup(before: .sidebar) {
                Button("CPU") { pen = .cpu }.keyboardShortcut("1")
                Button("Memory") { pen = .memory }.keyboardShortcut("2")
                Button("Disk") { pen = .disk }.keyboardShortcut("3")
                Divider()
                switch pen {
                case .cpu, .memory:
                    Toggle("Pause Updates", isOn: $processes.paused).keyboardShortcut("p", modifiers: [.command, .shift])
                case .disk:
                    if showsMessages {
                        Button("Reload") { Task { await messages.load() } }.keyboardShortcut("r")
                    } else {
                        Button(disk.isScanning ? "Stop Scan" : "Scan") { disk.toggleScan() }.keyboardShortcut("r")
                    }
                }
                Divider()
            }
        }
    }
}

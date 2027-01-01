import PigCore
import QuickLook
import SwiftUI

/// The Messages section of Disk.
struct MessagesView: View {
    @Bindable var model: MessagesModel
    let disk: DiskModel
    @Binding var showsMessages: Bool

    var body: some View {
        VStack(spacing: 0) {
            switch model.state {
            case .waiting:
                unloaded
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                unloaded
                problem(error)
            case .loaded:
                header
                Divider()
                options
                Divider()
                switch model.ranking {
                case .attachments: attachments
                case .conversations: conversations
                }
                Divider()
                footer
            }
        }
        .searchable(text: $model.search, prompt: "Person or file name")
        .toolbar {
            ToolbarItemGroup {
                Button("Quick Look", systemImage: "eye") { model.quickLook(model.selection) }
                    .disabled(model.selection.count != 1).help("Preview the selected attachment")
                Button("Export…", systemImage: "square.and.arrow.down") { model.export(model.selection) }
                    .disabled(model.selection.isEmpty).help("Save copies of the selected attachments")
                Button("Open in Messages", systemImage: "message") { model.openInMessages(model.selection) }
                    .disabled(model.selection.count != 1).help("Go to this message, where you can delete it")
            }
        }
        .quickLookPreview($model.preview)
        .task { await model.run() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.retryIfFailed() }
        }
        .alert("Messages", isPresented: isPresent($model.notice), presenting: model.notice) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    /// Keeps the way back to Files and Folders in its usual place.
    @ViewBuilder private var unloaded: some View {
        DiskHeader(model: disk)
        Divider()
        HStack {
            DiskSectionPicker(model: disk, showsMessages: $showsMessages)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        Divider()
    }

    private func problem(_ error: Error) -> some View {
        VStack(spacing: 14) {
            Text("🐷").font(.system(size: 56)).accessibilityHidden(true)
            Text("Find the attachments hogging your Messages").font(.title2)
            Text(error.localizedDescription).foregroundStyle(.secondary)
            if error as? MessageLibraryError == .noAccess {
                Text("Turn on Pigsty under Full Disk Access, then reopen it. Pigsty only reads your messages, and nothing leaves this Mac.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
                Text("Already on? It may be for an older copy. Remove Pigsty from the list with the − button, then add it again.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
                Button("Open Privacy Settings") { DiskModel.openFullDiskAccessSettings() }.buttonStyle(.borderedProminent)
            }
            Button("Try Again") { Task { await model.load() } }.disabled(model.isLoading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        let disk = model.volume?.total ?? 0
        let share = fraction(model.localBytes, of: disk)
        return CapacityHeader(
            headline: Format.disk(model.localBytes), title: "of Messages attachments on this Mac",
            used: Format.percent(share), total: "your \(Format.disk(disk)) disk", fraction: share, heat: .fine,
            details: [("Only in iCloud", Format.disk(model.cloudBytes))]
                + (model.deletedBytes > 0 ? [("Recently Deleted, still on disk", Format.disk(model.deletedBytes))] : []))
    }

    private var options: some View {
        HStack(spacing: 14) {
            DiskSectionPicker(model: disk, showsMessages: $showsMessages)
            Picker("Rank", selection: $model.ranking) {
                ForEach(MessagesModel.Ranking.allCases, id: \.self) { Text($0.rawValue) }
            }
            .labelsHidden().fixedSize()
            if model.ranking == .attachments, let conversation = model.conversation {
                Button { model.conversation = nil } label: {
                    Label(conversation.name, systemImage: "xmark.circle.fill").lineLimit(1)
                }
                .help("Show every conversation")
            }
            Spacer()
            Menu("Also Show") {
                Toggle("Only in iCloud", isOn: $model.includesCloud)
                Toggle("Recently Deleted", isOn: $model.includesDeleted)
            }
            .fixedSize()
            .help("Attachments only in iCloud don't use your disk. Recently deleted ones do, until they're deleted for good.")
            Picker("Kind", selection: $model.kind) {
                Text("All Kinds").tag(AttachmentKind?.none)
                Divider()
                ForEach(AttachmentKind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            .labelsHidden().fixedSize()
            Picker("Age", selection: $model.age) {
                ForEach(MessagesModel.Age.allCases, id: \.self) { Text($0.label) }
            }
            .labelsHidden().fixedSize()
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var attachments: some View {
        let biggest = max(model.rows.lazy.map(\.size).max() ?? 1, 1)
        let disk = model.volume?.total ?? 0
        return Table(model.rows, selection: $model.selection, sortOrder: $model.sort) {
            TableColumn("Size", value: \.size) { row in
                HStack(spacing: 4) {
                    if !row.attachment.isLocal {
                        Image(systemName: "icloud").foregroundStyle(.secondary).accessibilityLabel("Only in iCloud")
                    }
                    Text(Format.disk(row.size)).fontWeight(.medium).monospacedDigit()
                }
            }
            .width(min: 75, ideal: 85).alignment(.trailing)
            TableColumn("") { (row: AttachmentRow) in
                Bar(fraction: fraction(row.size, of: biggest)).frame(height: 7)
            }
            .width(min: 40, ideal: 70)
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { row in
                PigLabel(icon: Icons.type(row.attachment.kind == .linkPreview ? "webloc" : (row.name as NSString).pathExtension),
                         name: row.attachment.kind == .linkPreview ? "Link preview" : row.name,
                         snouts: row.attachment.isLocal ? Snouts.disk(fraction(row.size, of: disk)) : 0)
                    .help(row.name)
            }
            .width(min: 140, ideal: 240)
            TableColumn("From", value: \.from, comparator: .localizedStandard) { Text($0.from).lineLimit(1) }
                .width(min: 80, ideal: 140)
            TableColumn("Conversation", value: \.conversation, comparator: .localizedStandard) { row in
                HStack(spacing: 4) {
                    Text(row.conversation).lineLimit(1).foregroundStyle(.secondary)
                    if row.attachment.isRecentlyDeleted {
                        Image(systemName: "trash").foregroundStyle(.secondary)
                            .help("In Recently Deleted. It takes up space until it's deleted there too.")
                            .accessibilityLabel("Recently deleted")
                    }
                }
            }
            .width(min: 90, ideal: 160)
            TableColumn("Date", value: \.date) { row in
                Text(row.attachment.date?.formatted(date: .abbreviated, time: .omitted) ?? "–").monospacedDigit()
                    .help(row.attachment.date?.formatted(date: .long, time: .shortened) ?? "")
            }
            .width(min: 80, ideal: 95)
        }
        .fixedRowHeights()
        .contextMenu(forSelectionType: Int64.self) { ids in
            if !ids.isEmpty {
                if ids.count == 1 {
                    Button("Open in Messages") { model.openInMessages(ids) }
                    Button("Quick Look") { model.quickLook(ids) }
                }
                Button("Export…") { model.export(ids) }
            }
        } primaryAction: { model.openInMessages($0) }
        .onKeyPress(.space) {
            guard model.selection.count == 1 else { return .ignored }
            model.quickLook(model.selection)
            return .handled
        }
        .overlay { if model.rows.isEmpty { empty } }
    }

    private var conversations: some View {
        let biggest = max(model.conversations.lazy.map(\.size).max() ?? 1, 1)
        return Table(model.conversations, selection: $model.selectedConversations, sortOrder: $model.conversationSort) {
            TableColumn("Size", value: \.size) { Text(Format.disk($0.size)).fontWeight(.medium).monospacedDigit() }
                .width(min: 75, ideal: 85).alignment(.trailing)
            TableColumn("") { (row: ConversationRow) in
                Bar(fraction: fraction(row.size, of: biggest)).frame(height: 7)
            }
            .width(min: 60, ideal: 140)
            TableColumn("Conversation", value: \.name, comparator: .localizedStandard) { Text($0.name).lineLimit(1) }
                .width(min: 180, ideal: 380)
            TableColumn("Attachments", value: \.count) { Text($0.count, format: .number).monospacedDigit() }
                .width(min: 75, ideal: 85).alignment(.trailing)
            TableColumn("Latest", value: \.date) { row in
                Text(row.latest.attachment.date?.formatted(date: .abbreviated, time: .omitted) ?? "–").monospacedDigit()
            }
            .width(min: 80, ideal: 95)
        }
        .fixedRowHeights()
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let id = ids.first {
                Button("Show Attachments") { model.show(id) }
                Button("Open in Messages") { model.openInMessages(model.conversations.first { $0.id == id }?.latest) }
            }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { model.show(id) }
        }
        .overlay { if model.conversations.isEmpty { empty } }
    }

    private var empty: some View {
        ContentUnavailableView("No attachments match", systemImage: "message",
                               description: Text(model.includesCloud ? "" : "Use Also Show to see those that are only in iCloud."))
    }

    private var footer: some View {
        HStack {
            switch model.ranking {
            case .attachments:
                Text("\(model.rows.count) attachments, \(Format.disk(model.rows.reduce(0) { $0 + $1.size }))")
            case .conversations: Text("\(model.conversations.count) conversations")
            }
            if model.isLoading { ProgressView().controlSize(.small) }
            Spacer()
            switch model.contactsStatus {
            case .notDetermined:
                Button("Show Names from Contacts…") { Task { await model.askForContacts() } }.buttonStyle(.link)
            case .denied, .restricted:
                Button("Allow Contacts to See Names…") { ContactAccess.openSettings() }.buttonStyle(.link)
            default:
                Text("To delete, use Open in Messages")
            }
        }
        .footerStyle()
    }
}

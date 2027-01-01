import AppKit
import PigCore
import SwiftUI
import UniformTypeIdentifiers

/// An attachment with names filled in, ready to sort and search.
struct AttachmentRow: Identifiable, Equatable {
    var attachment: MessageAttachment
    var from: String
    var conversation: String
    var id: Int64 { attachment.id }
    var size: UInt64 { attachment.size }
    var name: String { attachment.name }
    var kind: String { attachment.kind.rawValue }
    var date: Date { attachment.date ?? .distantPast }
}

struct ConversationRow: Identifiable, Equatable {
    var id: String
    var name: String
    var size: UInt64
    var count: Int
    var latest: AttachmentRow
    var date: Date { latest.date }
}

@MainActor @Observable
final class MessagesModel {
    enum Ranking: String, CaseIterable { case attachments = "Attachments", conversations = "Conversations" }
    enum Age: Int, CaseIterable {
        case any = 0, month = 30, sixMonths = 182, year = 365, threeYears = 1095
        var label: String {
            switch self {
            case .any: "Any Age"
            case .month: "Over 1 Month"
            case .sixMonths: "Over 6 Months"
            case .year: "Over 1 Year"
            case .threeYears: "Over 3 Years"
            }
        }
    }
    enum State { case waiting, loaded, failed(Error) }

    /// Rows for attachments no conversation claims any more.
    static let noConversation = ""

    private(set) var state = State.waiting
    private(set) var isLoading = false
    private(set) var rows: [AttachmentRow] = []
    private(set) var conversations: [ConversationRow] = []
    private(set) var contactsStatus = ContactAccess.status
    private(set) var localBytes: UInt64 = 0
    private(set) var cloudBytes: UInt64 = 0
    private(set) var deletedBytes: UInt64 = 0
    private(set) var volume: VolumeInfo?

    var ranking = Ranking(rawValue: UserDefaults.standard.string(forKey: "messagesRanking") ?? "") ?? .attachments {
        didSet {
            UserDefaults.standard.set(ranking.rawValue, forKey: "messagesRanking")
            selection = []
            selectedConversations = []
        }
    }
    var selection: Set<Int64> = []
    var selectedConversations: Set<String> = []
    var search = "" { didSet { rebuild() } }
    var kind: AttachmentKind? { didSet { rebuild() } }
    var age = Age.any { didSet { rebuild() } }
    var includesCloud = false { didSet { rebuild() } }
    var includesDeleted = false { didSet { rebuild() } }
    /// Show only this conversation.
    var conversation: ConversationRow? { didSet { rebuild() } }
    var sort = [KeyPathComparator(\AttachmentRow.size, order: .reverse)] { didSet { rebuild() } }
    var conversationSort = [KeyPathComparator(\ConversationRow.size, order: .reverse)] { didSet { rebuild() } }

    /// The Quick Look panel's file: a copy, since its editing tools save changes.
    var preview: URL? { didSet { if preview == nil { removePreviews() } } }
    var notice: String?

    private let folder = UserDefaults.standard.string(forKey: "messagesFolder") ?? NSHomeDirectory() + "/Library/Messages"
    private var library = MessageLibrary()
    private var contacts = ContactBook()
    private var all: [AttachmentRow] = []
    private var loadedStamp: [Int] = []
    private let previews = FileManager.default.temporaryDirectory.appendingPathComponent("pigsty-previews")

    // MARK: Loading

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let folder = folder
        // Taken first, so a change during loading is noticed afterwards.
        let stamp = MessageLibrary.changeStamp(folder: folder)
        contactsStatus = ContactAccess.status
        let readsContacts = contactsStatus == .authorized && contacts.isEmpty
        do {
            let (library, book) = try await Task.detached(priority: .userInitiated) {
                (try MessageLibrary.load(folder: folder), readsContacts ? ContactAccess.read() : nil)
            }.value
            self.library = library
            if let book { contacts = book }
            volume = VolumeInfo(path: folder)
            state = .loaded
            loadedStamp = stamp
            fillInNames()
        } catch {
            state = .failed(error)
        }
    }

    /// Loads, then keeps up with Messages until the view goes away.
    func run() async {
        await load()
        // Phone numbers mean little, so ask for names straight away, but only
        // once there are messages to show, and not for a sample folder.
        if case .loaded = state, contactsStatus == .notDetermined,
           UserDefaults.standard.string(forKey: "messagesFolder") == nil { await askForContacts() }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if case .loaded = state, MessageLibrary.changeStamp(folder: folder) != loadedStamp { await load() }
        }
    }

    /// Full Disk Access may have been turned on in the meantime.
    func retryIfFailed() async {
        if case .failed = state { await load() }
    }

    func askForContacts() async {
        await ContactAccess.request()
        await load()
    }

    private func fillInNames() {
        var titles: [String: String] = [:]
        for chat in library.chats.values {
            let people = chat.participants.map(contacts.name(for:))
            titles[chat.id] = chat.name ?? (people.isEmpty ? contacts.name(for: chat.id) : people.formatted(.list(type: .and, width: .narrow)))
        }
        all = library.attachments.map { a in
            AttachmentRow(attachment: a, from: a.isFromMe ? "Me" : a.sender.map(contacts.name(for:)) ?? "Unknown",
                          conversation: a.chatID.flatMap { titles[$0] } ?? "No conversation")
        }
        localBytes = all.reduce(0) { $0 + ($1.attachment.isLocal ? $1.size : 0) }
        cloudBytes = all.reduce(0) { $0 + ($1.attachment.isLocal ? 0 : $1.size) }
        deletedBytes = all.reduce(0) { $0 + ($1.attachment.isLocal && $1.attachment.isRecentlyDeleted ? $1.size : 0) }
        rebuild()
    }

    private func rebuild() {
        let words = search.trimmingCharacters(in: .whitespaces)
        let cutoff = age == .any ? nil : Calendar.current.date(byAdding: .day, value: -age.rawValue, to: .now)
        let matching = all.filter { row in
            (includesCloud || row.attachment.isLocal)
                && (includesDeleted || !row.attachment.isRecentlyDeleted)
                && (kind == nil || row.attachment.kind == kind)
                && (cutoff.map { row.date < $0 } ?? true)
                && (words.isEmpty || [row.name, row.from, row.conversation].contains { $0.localizedCaseInsensitiveContains(words) })
        }
        conversations = Dictionary(grouping: matching) { $0.attachment.chatID ?? Self.noConversation }.map { id, rows in
            ConversationRow(id: id, name: rows[0].conversation, size: rows.reduce(0) { $0 + $1.size }, count: rows.count,
                            latest: rows.max { $0.date < $1.date }!)
        }
        .sorted(using: conversationSort + [KeyPathComparator(\.id)])
        rows = (conversation.map { c in matching.filter { ($0.attachment.chatID ?? Self.noConversation) == c.id } } ?? matching)
            .sorted(using: sort + [KeyPathComparator(\.id)])
        selection.formIntersection(rows.map(\.id))
        selectedConversations.formIntersection(conversations.map(\.id))
    }

    func show(_ id: ConversationRow.ID) {
        conversation = conversations.first { $0.id == id }
        ranking = .attachments
    }

    // MARK: Actions

    private func chosen(_ ids: Set<Int64>) -> [AttachmentRow] { rows.filter { ids.contains($0.id) } }

    /// Opens a conversation at the message an attachment came in.
    func openInMessages(_ row: AttachmentRow?) {
        guard let row else { return }
        guard let guid = row.attachment.messageGUID else {
            notice = "“\(row.name)” no longer belongs to a message, so there's nothing to open."
            return
        }
        var link = URLComponents(string: "messages://open")!
        link.queryItems = [URLQueryItem(name: "message-guid", value: guid)]
        if let url = link.url { NSWorkspace.shared.open(url) }
    }
    func openInMessages(_ ids: Set<Int64>) { openInMessages(chosen(ids).first) }

    func quickLook(_ ids: Set<Int64>) {
        guard let row = chosen(ids).first else { return }
        guard row.attachment.isLocal, let path = row.attachment.path else {
            notice = "“\(row.name)” is only in iCloud. Open it in Messages to download it."
            return
        }
        do {
            let folder = previews.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // On APFS a copy shares the original's storage, so this is instant.
            let copy = folder.appendingPathComponent(Self.fileName(row))
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: copy)
            preview = copy
        } catch { notice = error.localizedDescription }
    }

    private func removePreviews() { try? FileManager.default.removeItem(at: previews) }

    func export(_ ids: Set<Int64>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose where to save copies"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let rows = chosen(ids)
        Task {
            let result = await Task.detached { Self.copy(rows, to: folder) }.value
            notice = result.summary
            if !result.copied.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(result.copied) }
        }
    }

    struct ExportResult {
        var copied: [URL] = []
        var onlyInCloud = 0
        var failures: [String] = []
        /// Nil if everything was copied.
        var summary: String? {
            var lines: [String] = []
            if onlyInCloud > 0 { lines.append("\(onlyInCloud) only in iCloud: open them in Messages to download them first.") }
            lines += failures.prefix(5)
            if failures.count > 5 { lines.append("…and \(failures.count - 5) more.") }
            return lines.isEmpty ? nil : "Copied \(copied.count). Not copied:\n" + lines.joined(separator: "\n")
        }
    }

    /// Copies files, keeping their dates and never replacing anything.
    nonisolated static func copy(_ rows: [AttachmentRow], to folder: URL) -> ExportResult {
        var result = ExportResult()
        for row in rows {
            guard row.attachment.isLocal, let path = row.attachment.path else { result.onlyInCloud += 1; continue }
            let name = fileName(row) as NSString
            var target = folder.appendingPathComponent(name as String), n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                let ext = name.pathExtension
                target = folder.appendingPathComponent("\(name.deletingPathExtension) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
                n += 1
            }
            do {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: target)
                result.copied.append(target)
            } catch { result.failures.append("\(name): \(error.localizedDescription)") }
        }
        return result
    }

    /// The sender chose this name, so it must not be able to point elsewhere.
    nonisolated static func fileName(_ row: AttachmentRow) -> String {
        let name = row.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\0", with: "")
        return name.isEmpty || name == "." || name == ".." ? "Attachment" : name
    }
}

import Darwin
import Foundation
import SQLite3
import UniformTypeIdentifiers

public enum AttachmentKind: String, CaseIterable, Sendable {
    case photo = "Photos", video = "Videos", audio = "Audio", document = "Documents", linkPreview = "Link Previews"

    init(name: String, mime: String?, uti: String?) {
        if name.hasSuffix(".pluginPayloadAttachment") { self = .linkPreview; return }
        let type = mime.flatMap { UTType(mimeType: $0) } ?? uti.flatMap { UTType($0) }
            ?? UTType(filenameExtension: (name as NSString).pathExtension)
        switch type {
        case let t? where t.conforms(to: .image): self = .photo
        case let t? where t.conforms(to: .audio): self = .audio
        case let t? where t.conforms(to: .audiovisualContent): self = .video
        default: self = .document
        }
    }
}

public struct MessageAttachment: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var name: String
    public var kind: AttachmentKind
    /// Where the file is, or would be if it were downloaded.
    public var path: String?
    /// Disk space used, or the full size if the file isn't on this Mac.
    public var size: UInt64
    public var isLocal: Bool
    public var date: Date?
    public var isFromMe: Bool
    /// The sender's phone number or email address.
    public var sender: String?
    public var messageGUID: String?
    public var chatID: String?
    /// In Messages' Recently Deleted, still taking up space.
    public var isRecentlyDeleted: Bool
}

public struct MessageChat: Identifiable, Equatable, Sendable {
    /// Shared by the iMessage and SMS halves of one conversation.
    public var id: String
    /// Set only if someone named the group.
    public var name: String?
    /// Phone numbers and email addresses.
    public var participants: [String]
}

public enum MessageLibraryError: LocalizedError, Equatable {
    case noAccess, notFound, database(String)
    public var errorDescription: String? {
        switch self {
        case .noAccess: "macOS hasn't given Pigsty access to Messages."
        case .notFound: "There are no messages on this Mac."
        case .database(let why): "Couldn't read the Messages database: \(why)"
        }
    }
}

/// Every attachment in Messages. Only ever reads: the database is opened
/// read-only, and nothing here can write or delete.
public struct MessageLibrary: Equatable, Sendable {
    public var attachments: [MessageAttachment] = []
    public var chats: [String: MessageChat] = [:]

    public init() {}

    public static func load(folder: String = NSHomeDirectory() + "/Library/Messages") throws -> MessageLibrary {
        let file = folder + "/chat.db"
        let fd = Darwin.open(file, O_RDONLY)
        guard fd >= 0 else {
            throw errno == ENOENT ? MessageLibraryError.notFound : MessageLibraryError.noAccess
        }
        close(fd)
        do {
            return try read(Database(file, options: "mode=ro"), folder: folder)
        } catch MessageLibraryError.database {
            // A read-only connection can't always join the write-ahead log when
            // Messages isn't running. Then read the main file as it stands.
            return try read(Database(file, options: "immutable=1"), folder: folder)
        }
    }

    /// Differs whenever Messages has written to its database. Cheap enough to poll.
    public static func changeStamp(folder: String = NSHomeDirectory() + "/Library/Messages") -> [Int] {
        // New changes go to the write-ahead log first.
        ["chat.db", "chat.db-wal"].flatMap { file -> [Int] in
            var meta = stat()
            guard lstat(folder + "/" + file, &meta) == 0 else { return [-1] }
            return [Int(meta.st_ino), Int(meta.st_size), meta.st_mtimespec.tv_sec, meta.st_mtimespec.tv_nsec]
        }
    }

    private static func read(_ db: Database, folder: String) throws -> MessageLibrary {
        var library = MessageLibrary()
        var chatIDs: [Int64: String] = [:]
        try db.rows("SELECT ROWID, chat_identifier, display_name FROM chat") { row in
            let id = row.text(1) ?? "chat \(row.int(0))"
            chatIDs[row.int(0)] = id
            var chat = library.chats[id] ?? MessageChat(id: id, name: nil, participants: [])
            if let name = row.text(2), !name.isEmpty { chat.name = name }
            library.chats[id] = chat
        }
        try db.rows("SELECT j.chat_id, h.id FROM chat_handle_join j JOIN handle h ON h.ROWID = j.handle_id ORDER BY h.ROWID") { row in
            guard let chat = chatIDs[row.int(0)], let person = row.text(1) else { return }
            if library.chats[chat]?.participants.contains(person) == false { library.chats[chat]?.participants.append(person) }
        }

        // Only newer versions of macOS have Recently Deleted.
        let recoverable = try db.hasTable("chat_recoverable_message_join")
        let sql = """
            SELECT a.ROWID, a.filename, a.transfer_name, a.mime_type, a.uti, a.total_bytes, a.created_date,
                   m.guid, m.date, m.is_from_me, h.id, c.chat_id, \(recoverable ? "r.chat_id" : "NULL")
            FROM attachment a
            LEFT JOIN message_attachment_join j ON j.attachment_id = a.ROWID
            LEFT JOIN message m ON m.ROWID = j.message_id
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            LEFT JOIN chat_message_join c ON c.message_id = m.ROWID
            \(recoverable ? "LEFT JOIN chat_recoverable_message_join r ON r.message_id = m.ROWID" : "")
            GROUP BY a.ROWID
            """
        try db.rows(sql) { row in
            let path = row.text(1).map { expand($0, folder: folder) }
            let name = row.text(2) ?? path.map { ($0 as NSString).lastPathComponent } ?? "Attachment"
            let kind = AttachmentKind(name: name, mime: row.text(3), uti: row.text(4))
            let local = path.flatMap { diskUse($0, kind: kind) }
            let chat = row.optionalInt(11), deletedFrom = row.optionalInt(12)
            library.attachments.append(MessageAttachment(
                id: row.int(0), name: name, kind: kind, path: path,
                size: local ?? UInt64(max(0, row.int(5))), isLocal: local != nil,
                date: date(row.int(8)) ?? date(row.int(6)), isFromMe: row.int(9) != 0, sender: row.text(10),
                messageGUID: row.text(7), chatID: (chat ?? deletedFrom).flatMap { chatIDs[$0] },
                isRecentlyDeleted: deletedFrom != nil))
        }
        return library
    }

    /// The database stores paths as ~/Library/Messages/Attachments/….
    static func expand(_ path: String, folder: String) -> String {
        let usual = "~/Library/Messages/"
        if path.hasPrefix(usual) { return folder + "/" + path.dropFirst(usual.count) }
        return path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst(1) : path
    }

    /// Nanoseconds since 2001, or seconds in databases from before macOS 10.13.
    static func date(_ value: Int64) -> Date? {
        guard value > 0 else { return nil }
        return Date(timeIntervalSinceReferenceDate: value > 100_000_000_000 ? Double(value) / 1e9 : Double(value))
    }

    /// Space a file takes up, or nil if it isn't on this Mac.
    static func diskUse(_ path: String, kind: AttachmentKind) -> UInt64? {
        var meta = stat()
        guard lstat(path, &meta) == 0, meta.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        if meta.st_mode & S_IFMT == S_IFDIR {   // e.g. a Pages document
            return try? DiskScanner(root: path, options: ScanOptions()).scan().bytes
        }
        var bytes = UInt64(max(0, meta.st_blocks)) * 512
        // A Live Photo's video sits beside it and isn't listed.
        if kind == .photo, lstat((path as NSString).deletingPathExtension + ".MOV", &meta) == 0 {
            bytes += UInt64(max(0, meta.st_blocks)) * 512
        }
        return bytes
    }
}

// MARK: - SQLite

private final class Database {
    private var db: OpaquePointer?

    init(_ path: String, options: String) throws {
        // ? and # would end the path in a URI.
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let code = sqlite3_open_v2("file:\(escaped)?\(options)", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard code == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "error \(code)"
            sqlite3_close_v2(db)
            db = nil
            throw MessageLibraryError.database(message)
        }
        sqlite3_busy_timeout(db, 2_000)
    }
    deinit { sqlite3_close_v2(db) }

    struct Row {
        let statement: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func optionalInt(_ i: Int32) -> Int64? { sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : int(i) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
    }

    func rows(_ sql: String, _ body: (Row) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        var code = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        if code == SQLITE_OK {
            repeat {
                code = sqlite3_step(statement)
                if code == SQLITE_ROW { body(Row(statement: statement)) }
            } while code == SQLITE_ROW
        }
        guard code == SQLITE_DONE else { throw MessageLibraryError.database(String(cString: sqlite3_errmsg(db))) }
    }

    func hasTable(_ name: String) throws -> Bool {
        var found = false
        try rows("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '\(name)'") { _ in found = true }
        return found
    }
}

import Foundation
import SQLite3
import Testing
@testable import PigCore

/// A stand-in for ~/Library/Messages with the same tables.
final class FakeMessages {
    let folder = NSTemporaryDirectory() + "pigsty-messages # ? " + UUID().uuidString
    private var db: OpaquePointer?

    init(recoverable: Bool = true) {
        try! FileManager.default.createDirectory(atPath: folder + "/Attachments", withIntermediateDirectories: true)
        sqlite3_open(folder + "/chat.db", &db)
        run("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY, guid TEXT, created_date INTEGER, filename TEXT, uti TEXT, mime_type TEXT, transfer_name TEXT, total_bytes INTEGER);
            CREATE TABLE message (ROWID INTEGER PRIMARY KEY, guid TEXT, handle_id INTEGER, date INTEGER, is_from_me INTEGER);
            CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);
            CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, guid TEXT, chat_identifier TEXT, display_name TEXT);
            CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER);
            INSERT INTO handle VALUES (1, '+15550101234'), (2, 'sam@example.com');
            INSERT INTO chat VALUES (1, 'a', '+15550101234', ''), (2, 'b', '+15550101234', NULL), (3, 'c', 'chat99', 'Trip');
            INSERT INTO chat_handle_join VALUES (1, 1), (2, 1), (3, 1), (3, 2);
            """)
        if recoverable { run("CREATE TABLE chat_recoverable_message_join (chat_id INTEGER, message_id INTEGER, delete_date INTEGER)") }
    }
    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(atPath: folder)
    }
    func run(_ sql: String) {
        var why: UnsafeMutablePointer<CChar>?
        precondition(sqlite3_exec(db, sql, nil, nil, &why) == SQLITE_OK, why.map { String(cString: $0) } ?? "")
    }
    /// An attachment in its own message. `bytes` on disk, or nil if only in iCloud.
    func add(_ id: Int, _ name: String, mime: String, bytes: Int?, total: Int, join: String = "chat_message_join", chat: Int, from: Int = 1) {
        if let bytes {
            try! Data(repeating: 1, count: bytes).write(to: URL(fileURLWithPath: "\(folder)/Attachments/\(name)"))
        }
        run("""
            INSERT INTO attachment VALUES (\(id), 'g\(id)', 0, '~/Library/Messages/Attachments/\(name)', NULL, '\(mime)', '\(name)', \(total));
            INSERT INTO message VALUES (\(id), 'M-\(id)', \(from), 700000000000000000, \(from == 0 ? 1 : 0));
            INSERT INTO message_attachment_join VALUES (\(id), \(id));
            INSERT INTO \(join) (chat_id, message_id) VALUES (\(chat), \(id));
            """)
    }
}

@Suite struct MessagesTests {
    @Test func readsAttachments() throws {
        let fake = FakeMessages()
        fake.add(1, "clip.mov", mime: "video/quicktime", bytes: 200_000, total: 200_000, chat: 1)
        fake.add(2, "cloud.heic", mime: "image/heic", bytes: nil, total: 3_000_000, chat: 3, from: 2)
        fake.add(3, "mine.pdf", mime: "application/pdf", bytes: 10, total: 10, chat: 2, from: 0)
        fake.add(4, "gone.m4a", mime: "audio/x-m4a", bytes: 10, total: 10, join: "chat_recoverable_message_join", chat: 1)
        fake.run("INSERT INTO attachment VALUES (5, 'g5', 0, NULL, NULL, NULL, NULL, 0)")
        let library = try MessageLibrary.load(folder: fake.folder)   // while the writer is still connected
        let a = Dictionary(uniqueKeysWithValues: library.attachments.map { ($0.id, $0) })
        #expect(a.count == 5)
        #expect(a[1]?.isLocal == true && a[1]!.size >= 200_000 && a[1]?.kind == .video && a[1]?.sender == "+15550101234")
        #expect(a[1]?.messageGUID == "M-1" && a[1]?.date == Date(timeIntervalSinceReferenceDate: 700_000_000))
        #expect(a[2]?.isLocal == false && a[2]?.size == 3_000_000 && a[2]?.kind == .photo && a[2]?.chatID == "chat99")
        #expect(a[3]?.isFromMe == true && a[3]?.kind == .document)
        #expect(a[1]?.chatID == a[3]?.chatID)   // iMessage and SMS with one person
        #expect(a[4]?.isRecentlyDeleted == true && a[4]?.chatID == "+15550101234" && a[4]?.kind == .audio)
        #expect(a[5]?.chatID == nil && a[5]?.isLocal == false)
        #expect(library.chats["chat99"] == MessageChat(id: "chat99", name: "Trip", participants: ["+15550101234", "sam@example.com"]))
        #expect(library.chats["+15550101234"]?.name == nil)
    }
    @Test func worksWithoutRecentlyDeleted() throws {
        let fake = FakeMessages(recoverable: false)
        fake.add(1, "a.jpg", mime: "image/jpeg", bytes: 10, total: 10, chat: 1)
        #expect(try MessageLibrary.load(folder: fake.folder).attachments.count == 1)
    }
    @Test func noticesDeletions() throws {
        let fake = FakeMessages()
        fake.add(1, "a.jpg", mime: "image/jpeg", bytes: 10, total: 10, chat: 1)
        let before = MessageLibrary.changeStamp(folder: fake.folder)
        _ = try MessageLibrary.load(folder: fake.folder)
        #expect(MessageLibrary.changeStamp(folder: fake.folder) == before)   // reading isn't a change
        fake.run("DELETE FROM chat_message_join; INSERT INTO chat_recoverable_message_join VALUES (1, 1, 0)")
        #expect(MessageLibrary.changeStamp(folder: fake.folder) != before)
        #expect(try MessageLibrary.load(folder: fake.folder).attachments[0].isRecentlyDeleted)
    }
    @Test func countsLivePhotoVideos() throws {
        let fake = FakeMessages()
        fake.add(1, "IMG_1.HEIC", mime: "image/heic", bytes: 4096, total: 4096, chat: 1)
        try Data(repeating: 1, count: 100_000).write(to: URL(fileURLWithPath: fake.folder + "/Attachments/IMG_1.MOV"))
        #expect(try MessageLibrary.load(folder: fake.folder).attachments[0].size >= 104_000)
    }
    @Test func changesNothing() throws {
        let fake = FakeMessages()
        fake.add(1, "a.jpg", mime: "image/jpeg", bytes: 10, total: 10, chat: 1)
        let files = ["chat.db", "chat.db-wal", "Attachments/a.jpg"].map { URL(fileURLWithPath: fake.folder + "/" + $0) }
        let before = try files.map { try Data(contentsOf: $0) }
        _ = try MessageLibrary.load(folder: fake.folder)
        #expect(try files.map { try Data(contentsOf: $0) } == before)
    }
    @Test func explainsFailures() throws {
        #expect(throws: MessageLibraryError.notFound) { try MessageLibrary.load(folder: "/no/such/folder") }
        let fake = FakeMessages()
        chmod(fake.folder + "/chat.db", 0)
        #expect(throws: MessageLibraryError.noAccess) { try MessageLibrary.load(folder: fake.folder) }
    }
}

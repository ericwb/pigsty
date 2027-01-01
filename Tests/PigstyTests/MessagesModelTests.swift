import Foundation
@testable import PigCore
import Testing
@testable import Pigsty

@Suite struct ExportTests {
    func row(_ name: String, path: String?, local: Bool = true) -> AttachmentRow {
        AttachmentRow(attachment: MessageAttachment(id: 1, name: name, kind: .photo, path: path, size: 1, isLocal: local, date: nil,
                                                    isFromMe: false, sender: nil, messageGUID: nil, chatID: nil, isRecentlyDeleted: false),
                      from: "", conversation: "")
    }
    @Test func copiesWithoutReplacing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let out = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("a.jpg")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: out.appendingPathComponent("a.jpg"))
        let result = MessagesModel.copy([row("a.jpg", path: source.path), row("../../a.jpg", path: source.path),
                                         row("c.jpg", path: nil, local: false), row("d.jpg", path: "/no/such")], to: out)
        #expect(result.copied.map(\.lastPathComponent) == ["a 2.jpg", "..-..-a.jpg"])
        #expect(result.onlyInCloud == 1 && result.failures.count == 1 && result.summary != nil)
        #expect(try String(contentsOf: out.appendingPathComponent("a.jpg"), encoding: .utf8) == "old")
        #expect(FileManager.default.fileExists(atPath: source.path))
    }
}

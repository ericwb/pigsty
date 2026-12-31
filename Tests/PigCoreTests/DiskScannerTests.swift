import Foundation
import Testing
@testable import PigCore

/// A scratch folder, removed when the test ends.
private final class Scratch {
    let path: String
    init() {
        let dir = NSTemporaryDirectory() + "pigsty-" + UUID().uuidString
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        path = realpath(dir, nil).map { p in defer { free(p) }; return String(cString: p) }!
    }
    deinit {
        chmod(path + "/locked", 0o700)
        try? FileManager.default.removeItem(atPath: path)
    }
    @discardableResult func file(_ rel: String, _ size: Int) -> String {
        let p = path + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! Data(repeating: 120, count: size).write(to: URL(fileURLWithPath: p))
        return p
    }
    func scan(_ change: (inout ScanOptions) -> Void = { _ in }) throws -> DiskScan {
        var o = ScanOptions()
        o.apparentSize = true
        change(&o)
        return try DiskScanner(root: path, options: o).scan()
    }
    func rel(_ hits: [DiskHit]) -> [String] { hits.map { String($0.path.dropFirst(path.count + 1)) } }
}

@Suite struct DiskScannerTests {
    @Test func ranksFiles() throws {
        let s = Scratch()
        s.file("small", 10); s.file("a/big", 3000); s.file("a/b/mid", 200)
        let r = try s.scan { $0.topFiles = 2 }
        #expect(r.files == 3 && r.bytes == 3210 && r.unreadable == 0)
        #expect(s.rel(r.topFiles) == ["a/big", "a/b/mid"])
        #expect(r.topFiles[0].modified != nil)
    }
    @Test func keepsTheBiggestOfMany() throws {
        let s = Scratch()
        for i in 1...300 { s.file("d\(i % 7)/f\(i)", i) }
        let r = try s.scan { $0.topFiles = 5 }
        #expect(r.topFiles.map(\.size) == [300, 299, 298, 297, 296])
    }
    @Test func ranksFolders() throws {
        let s = Scratch()
        s.file("top", 5); s.file("a/x", 100); s.file("a/b/c/d/y", 1000); s.file("e/z", 50)
        let r = try s.scan { $0.folderDepth = 2 }
        #expect(r.folders.map(\.size) == [1100, 1000, 50, 5])
        #expect(r.folders.map(\.depth) == [1, 2, 1, 0])
        #expect(s.rel(Array(r.folders.prefix(3))) == ["a", "a/b", "e"])
        #expect(r.folders[0].files == 2)
        #expect(r.folders[3].path == s.path)
    }
    @Test func filtersByName() throws {
        let s = Scratch()
        s.file("Movie.ISO", 70); s.file("d/other.txt", 900)
        let r = try s.scan { $0.filter = ".iso" }
        #expect(r.files == 2 && r.bytes == 970)   // totals cover everything scanned
        #expect(s.rel(r.topFiles) == ["Movie.ISO"])
        #expect(r.folders.map(\.size) == [70])
    }
    @Test func linksCountOnce() throws {
        let s = Scratch()
        let real = s.file("real", 500)
        try FileManager.default.linkItem(atPath: real, toPath: s.path + "/hard")
        try FileManager.default.createSymbolicLink(atPath: s.path + "/loop", withDestinationPath: s.path)
        let r = try s.scan()
        #expect(r.files == 2)   // the file and the symlink itself
        #expect(r.topFiles[0].size == 500 && r.topFiles.filter { $0.size == 500 }.count == 1)
    }
    @Test(arguments: [".txt", ".log"]) func filterFindsLinksByAnyName(filter: String) throws {
        let s = Scratch()
        // Whichever name the folder lists first, each file has one that matches
        // and one that doesn't.
        for i in 0..<20 {
            let log = s.file("f\(i).log", 1000 + i)
            try FileManager.default.linkItem(atPath: log, toPath: s.path + "/g\(i).txt")
            try FileManager.default.linkItem(atPath: log, toPath: s.path + "/h\(i).txt")
        }
        let r = try s.scan { $0.filter = filter }
        #expect(r.files == 20 && r.bytes == 20_190)
        #expect(r.topFiles.count == 20 && r.topFiles.allSatisfy { $0.path.hasSuffix(filter) })
        #expect(r.folders.map(\.files) == [20] && r.folders.map(\.size) == [20_190])
    }
    @Test func sparseFilesShowRealUse() throws {
        let s = Scratch()
        let p = s.file("sparse", 1)
        truncate(p, 100_000_000)
        #expect(try s.scan().bytes == 100_000_000)
        #expect(try s.scan { $0.apparentSize = false }.bytes < 1_000_000)
    }
    @Test func countsUnreadableFolders() throws {
        let s = Scratch()
        s.file("locked/x", 10); s.file("ok", 20)
        chmod(s.path + "/locked", 0)
        let r = try s.scan()
        #expect(r.unreadable == 1 && r.bytes == 20)
    }
    @Test func missingRootThrows() {
        #expect(throws: ScanError.self) { try DiskScanner(root: "/no/such/folder", options: .init()).scan() }
    }
    @Test func cancels() async throws {
        let scanner = DiskScanner(root: "/usr", options: .init())
        scanner.cancel()
        await #expect(throws: CancellationError.self) { try await scanner.run() }
    }
    @Test func volumeIsSane() throws {
        let v = try #require(VolumeInfo(path: "/"))
        #expect(v.total > 0 && v.available < v.total)
    }
}

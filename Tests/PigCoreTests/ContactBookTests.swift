import Testing
@testable import PigCore

@Suite struct ContactBookTests {
    @Test func matchesContacts() {
        var book = ContactBook()
        book.add("Ana", handles: ["(555) 010-1234", "Ana@Example.com"])
        #expect(book.name(for: "+15550101234") == "Ana")
        #expect(book.name(for: "ana@example.com") == "Ana")
        #expect(book.name(for: "+15550109999") == "+15550109999")
        #expect(book.name(for: "26262") == "26262")
    }
}

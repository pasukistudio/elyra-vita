import Foundation
import Testing
@testable import Elyra_Vita

struct InvitationLinkTests {
    /// So sieht ein Code von `create_invitation` aus: UUID ohne Bindestriche.
    private let code = "0f1e2d3c4b5a69788796a5b4c3d2e1f0"

    private func parse(_ string: String) -> String? {
        URL(string: string).flatMap(InvitationLink.code(from:))
    }

    @Test func buildsLinkAndReadsItBack() throws {
        let url = try #require(InvitationLink.url(for: code))
        #expect(url.absoluteString == "https://pasukistudio.de/vita/join/?code=\(code)")
        #expect(InvitationLink.code(from: url) == code)
    }

    @Test func buildNormalizesAndRejectsInvalidCodes() {
        #expect(InvitationLink.url(for: " \(code.uppercased())\n")?.absoluteString
            == "https://pasukistudio.de/vita/join/?code=\(code)")
        #expect(InvitationLink.url(for: "") == nil)
        #expect(InvitationLink.url(for: "abc123") == nil)
        #expect(InvitationLink.shareText(for: "") == nil)
    }

    @Test func shareTextContainsLinkAndCode() throws {
        let text = try #require(InvitationLink.shareText(for: code))
        #expect(text.contains("https://pasukistudio.de/vita/join/?code=\(code)"))
        #expect(text.contains("Code eingeben: \(code)"))
    }

    @Test func acceptsValidVariants() {
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code)") == code)
        #expect(parse("https://pasukistudio.de/vita/join?code=\(code)") == code)
        #expect(parse("HTTPS://PasukiStudio.de/vita/join/?code=\(code.uppercased())") == code)
    }

    @Test func rejectsWrongSchemeHostOrPath() {
        #expect(parse("http://pasukistudio.de/vita/join/?code=\(code)") == nil)
        #expect(parse("elyravita://pasukistudio.de/vita/join/?code=\(code)") == nil)
        #expect(parse("https://www.pasukistudio.de/vita/join/?code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de.example.com/vita/join/?code=\(code)") == nil)
        #expect(parse("https://example.com/vita/join/?code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de/vita/joinx/?code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/extra?code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de/budget/join/?code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de/?code=\(code)") == nil)
        #expect(parse("https://user:pw@pasukistudio.de/vita/join/?code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de:8443/vita/join/?code=\(code)") == nil)
    }

    @Test func rejectsBadCodes() {
        #expect(parse("https://pasukistudio.de/vita/join/") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=abc123") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code)0") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(String(repeating: "a", count: 500))") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code.dropLast())g") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code.dropLast(2))%27%3B") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code.dropLast())%20") == nil)
        // Volle Breite oder andere Schriften sind keine Hex-Ziffern.
        #expect(InvitationLink.normalizedCode(String(code.dropLast()) + "ａ") == nil)
        #expect(InvitationLink.normalizedCode("0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0") == nil)
    }

    @Test func rejectsDuplicateOrExtraQueryAndFragment() {
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code)&code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code)&utm_source=x") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?Code=\(code)") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code)#x") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/?code=\(code)#") == nil)
        #expect(parse("https://pasukistudio.de/vita/join/#code=\(code)") == nil)
    }

    @Test func inputAcceptsCodeOrPastedLink() {
        #expect(InvitationLink.code(fromInput: "  \(code) ") == code)
        #expect(InvitationLink.code(fromInput: "https://pasukistudio.de/vita/join/?code=\(code)\n") == code)
        #expect(InvitationLink.code(fromInput: "https://example.com/?code=\(code)") == nil)
        #expect(InvitationLink.code(fromInput: "") == nil)
        #expect(InvitationLink.code(fromInput: "ABC 123") == nil)
    }
}

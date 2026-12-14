import Foundation
import Testing
@testable import dictate

struct UpdateTests {
    @Test(arguments: [
        ("v1.2.3", "1.2.3"), ("1.2.3", "1.2.3"), ("v0.2.0-3-gabc1234", "0.2.0"),
        ("0.10.0", "0.10.0"), (" v2.0.1 ", "2.0.1"), ("v1.0.0+build", "1.0.0"),
    ])
    func versionsParse(text: String, expected: String) {
        #expect(Update.Version(text)?.description == expected)
    }

    @Test(arguments: ["dev", "", "v1.2", "1.2.3.4", "v1.2.x", "release-1.2.3", "1.2.3beta"])
    func notVersions(text: String) {
        #expect(Update.Version(text) == nil)
    }

    @Test func versionsCompareByNumberNotText() throws {
        let v = { (s: String) throws -> Update.Version in try #require(Update.Version(s)) }
        #expect(try v("0.10.0") > v("0.9.9"))
        #expect(try v("1.0.0") > v("0.99.99"))
        #expect(try v("0.2.1") > v("0.2.0-5-gabc"))
        #expect(try !(v("0.2.0") > v("0.2.0-5-gabc")))
    }

    func feed(tag: String, body: String? = "- feat one") -> Data {
        var o: [String: Any] = ["tag_name": tag, "html_url": "https://github.com/x/y/releases/tag/\(tag)"]
        if let body { o["body"] = body }
        return try! JSONSerialization.data(withJSONObject: o)
    }

    @Test func releaseFromGitHubJSON() throws {
        let r = try #require(Update.release(from: feed(tag: "v0.3.0")))
        #expect(r.tag == "v0.3.0")
        #expect(r.version.description == "0.3.0")
        #expect(r.url.absoluteString.hasSuffix("/v0.3.0"))
        #expect(r.notes == "- feat one")
        #expect(Update.release(from: feed(tag: "v0.3.0", body: nil))?.notes == "")
    }

    @Test func notAReleaseIsNil() {
        #expect(Update.release(from: feed(tag: "nightly")) == nil)
        #expect(Update.release(from: Data("{\"message\":\"Not Found\"}".utf8)) == nil)
        #expect(Update.release(from: Data("<html>".utf8)) == nil)
    }

    @Test func onlyANewerReleaseIsOffered() throws {
        let r = try #require(Update.release(from: feed(tag: "v0.3.0")))
        #expect(Update.isNewer(r, than: Update.Version("0.2.0")))
        #expect(Update.isNewer(r, than: Update.Version("0.2.9-12-gabc")))
        #expect(!Update.isNewer(r, than: Update.Version("0.3.0")))
        #expect(!Update.isNewer(r, than: Update.Version("0.3.0-2-gabc")))
        #expect(!Update.isNewer(r, than: Update.Version("0.4.0")))
        // A build with no version (run from .build) never asks.
        #expect(!Update.isNewer(r, than: nil))
    }

    @Test func excerptKeepsTheFirstLinesWithoutMarkdown() {
        let notes = """
            ## New

            - **Clean** style drops `um`
            * second
            - third
            - fourth
            """
        #expect(Update.excerpt(notes) == ["Clean style drops um", "second", "third"])
        #expect(Update.excerpt(String(repeating: "a", count: 100), width: 10) == ["aaaaaaaaa…"])
        #expect(Update.excerpt("") == [])
    }
}

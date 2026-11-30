import Foundation
import Testing
@testable import SweepCore

private let home = "/Users/tester"

@Suite("Glob: parsing")
struct GlobParseTests {
    @Test("a relative pattern is rejected")
    func relativeRejected() {
        #expect(throws: GlobParseError.notAbsolute("Library/Caches/*")) {
            try Glob.parse("Library/Caches/*")
        }
    }

    @Test("an empty pattern is rejected")
    func emptyRejected() {
        #expect(throws: GlobParseError.empty) { try Glob.parse("") }
    }

    @Test("unsupported characters are rejected")
    func unsupportedRejected() {
        #expect(throws: GlobParseError.unsupportedCharacter("?")) {
            try Glob.parse("/tmp/foo?")
        }
        #expect(throws: GlobParseError.unsupportedCharacter("[")) {
            try Glob.parse("/tmp/[abc]")
        }
    }

    @Test("an embedded * inside a component is rejected")
    func embeddedWildcardRejected() {
        #expect(throws: GlobParseError.unsupportedWildcard("Foo*")) {
            try Glob.parse("/Users/tester/Downloads/Foo*")
        }
    }
}

@Suite("Glob: matching")
struct GlobMatchTests {
    @Test("* does not cross a component boundary")
    func starIsSingleComponent() throws {
        let glob = try Glob.parse("\(home)/Library/Caches/*")
        #expect(glob.matches("\(home)/Library/Caches/com.apple.Safari"))
        #expect(!glob.matches("\(home)/Library/Caches/com.apple.Safari/Cache.db"))
    }

    @Test("** crosses component boundaries")
    func globstarSpansComponents() throws {
        let glob = try Glob.parse("\(home)/Library/Caches/**")
        #expect(glob.matches("\(home)/Library/Caches"))
        #expect(glob.matches("\(home)/Library/Caches/a/b/c"))
    }

    @Test("matching is case-insensitive")
    func caseInsensitive() throws {
        let glob = try Glob.parse("\(home)/Library/Caches/*")
        #expect(glob.matches("\(home)/library/caches/FOO"))
    }

    @Test("NFD and NFC are equivalent")
    func unicodeNormalization() throws {
        let composed = "\(home)/Library/Caches/café"
        let decomposed = "\(home)/Library/Caches/cafe\u{0301}"
        #expect(try Glob.parse(composed).matches(decomposed))
    }

    @Test("a trailing slash is ignored")
    func trailingSlash() throws {
        let glob = try Glob.parse("\(home)/Library/Caches/*")
        #expect(glob.matches("\(home)/Library/Caches/foo/"))
    }
}

@Suite("Glob: relations")
struct GlobRelationTests {
    @Test("a broad root contains a narrow one")
    func subsetOfGlobstar() throws {
        let narrow = try Glob.parse("\(home)/Library/Caches/*")
        let wide = try Glob.parse("\(home)/Library/Caches/**")
        #expect(narrow.subset(of: wide))
        #expect(!wide.subset(of: narrow))
    }

    @Test("a middle * is covered by **")
    func subsetMiddleStar() throws {
        let narrow = try Glob.parse("\(home)/Library/Application Support/*/Caches/*")
        let wide = try Glob.parse("\(home)/Library/Application Support/*/Caches/**")
        #expect(narrow.subset(of: wide))
    }

    @Test("different branches do not intersect")
    func disjoint() throws {
        let caches = try Glob.parse("\(home)/Library/Caches/*")
        let logs = try Glob.parse("\(home)/Library/Logs/*")
        #expect(!caches.intersects(logs))
        #expect(!caches.subset(of: logs))
    }

    @Test("different nesting levels do not intersect directly")
    func nestedLevelsAreDisjoint() throws {
        let parent = try Glob.parse("\(home)/Library/Caches/*")
        let child = try Glob.parse("\(home)/Library/Caches/Foo/*")
        // parent matches exactly one segment after Caches, child matches two.
        #expect(!parent.intersects(child))
        // Nesting is detected via the "parent + /**" subset.
        let parentTree = try Glob.parse("\(home)/Library/Caches/*/**")
        #expect(child.subset(of: parentTree))
    }

    @Test("identical patterns are compatible")
    func identical() throws {
        let glob = try Glob.parse("\(home)/Downloads/*")
        #expect(glob.subset(of: glob))
        #expect(glob.intersects(glob))
    }
}

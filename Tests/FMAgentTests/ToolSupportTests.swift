import Foundation
import Testing

@testable import FMAgent

@Suite("Path confinement")
struct ProjectRootTests {
    /// A throwaway project with a symlink that escapes it.
    static let project: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "fmacp-root-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url.appending(path: "src"), withIntermediateDirectories: true)
        try! "x".write(to: url.appending(path: "src/a.swift"), atomically: true, encoding: .utf8)
        try! FileManager.default.createSymbolicLink(at: url.appending(path: "escape"), withDestinationURL: URL(filePath: "/etc"))
        try! FileManager.default.createSymbolicLink(at: url.appending(path: "inner"), withDestinationURL: url.appending(path: "src"))
        return url
    }()

    let root = ProjectRoot(cwd: Self.project.path(percentEncoded: false))

    @Test(
        "Paths inside the project resolve",
        arguments: [
            ("src/a.swift", "src/a.swift"),
            ("./src/../src/a.swift", "src/a.swift"),
            ("", "."),
            (".", "."),
            ("src/new-file.swift", "src/new-file.swift"),
            ("inner/a.swift", "src/a.swift"),
        ])
    func inside(_ given: String, _ expected: String) throws {
        #expect(try root.resolve(given).relative == expected)
    }

    @Test("Absolute paths inside the project resolve")
    func absoluteInside() throws {
        let location = try root.resolve(root.path + "/src/a.swift")
        #expect(location.relative == "src/a.swift")
        #expect(location.absolute == root.path + "/src/a.swift")
    }

    @Test(
        "Paths outside the project are refused",
        arguments: [
            "/etc/hosts", "..", "../outside.txt", "src/../../x", "escape/hosts", "escape", "~/.ssh/id_rsa",
        ])
    func outside(_ given: String) {
        #expect(throws: ToolFailure.self) { try root.resolve(given) }
    }
}

@Suite("Output cap")
struct OutputCapTests {
    @Test("Stops at 400 lines")
    func lineCap() {
        let (kept, dropped) = OutputCap.standard.fit((1...1_000).map { "line \($0)" })
        #expect(kept.count == 400)
        #expect(dropped == 600)
    }

    @Test("Stops at ~16K characters before 400 lines")
    func characterCap() {
        let (kept, dropped) = OutputCap.standard.fit(Array(repeating: String(repeating: "x", count: 999), count: 100))
        #expect(kept.count == 16)
        #expect(dropped == 84)
    }

    @Test("read_file reports truncation and where to continue")
    func readFileTruncation() {
        let content = (1...1_200).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let result = ReadFileTool.format(content, path: "big.txt", startLine: 1, lineCount: 400)
        #expect(result.text.hasPrefix("big.txt, lines 1–400 of 1200:\n"))
        #expect(result.text.hasSuffix("[truncated: 800 more lines. Call read_file with startLine: 401 to continue.]"))
    }

    @Test("read_file from an offset counts lines from there")
    func readFileOffset() {
        let result = ReadFileTool.format("a\nb\nc\n", path: "f", startLine: 10, lineCount: 2)
        #expect(result.text == "f, lines 10–11 of 12:\na\nb\n[truncated: 1 more lines. Call read_file with startLine: 12 to continue.]")
    }
}

@Suite("Folder grants")
struct FolderGrantsTests {
    @Test(
        "A folder contains itself and its descendants",
        arguments: [
            ("/Users/you/Developer", "/Users/you/Developer"),
            ("/Users/you/Developer", "/Users/you/Developer/app"),
            ("/Users/you/Developer/", "/Users/you/Developer/app/src"),
            ("/", "/Users/you"),
        ])
    func contains(_ folder: String, _ path: String) {
        #expect(FolderGrants.contains(folder, path))
    }

    @Test(
        "Siblings, parents, and shared prefixes are not contained",
        arguments: [
            ("/Users/you/Developer", "/Users/you/Developer-old"),
            ("/Users/you/Developer", "/Users/you"),
            ("/Users/you/Developer", "/Users/you/Documents/app"),
            ("/Users/you/Developer", "/Users/you/Developer/../Documents"),
        ])
    func excludes(_ folder: String, _ path: String) {
        #expect(!FolderGrants.contains(folder, path))
    }

    @Test("Outside the sandbox every folder is covered")
    func unsandboxed() {
        #expect(FolderGrants.covers("/nonexistent/project"))
    }
}

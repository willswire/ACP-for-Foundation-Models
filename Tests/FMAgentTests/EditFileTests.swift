import Testing

@testable import FMAgent

@Suite("edit_file matching")
struct EditFileTests {
    let text = "let a = 1\nlet b = 2\nlet a = 1\nprint(b)\n"

    @Test("Replaces a unique span and reports its lines")
    func unique() throws {
        let edit = try EditFileTool.apply("print(b)", "print(b)\nprint(a)", to: text, path: "f.swift")
        #expect(edit.newText == "let a = 1\nlet b = 2\nlet a = 1\nprint(b)\nprint(a)\n")
        #expect(edit.firstLine == 4)
        #expect(edit.lastLine == 5)
    }

    @Test("Refuses an ambiguous oldString and says how many matches")
    func ambiguous() {
        #expect {
            try EditFileTool.apply("let a = 1", "let a = 3", to: text, path: "f.swift")
        } throws: { error in
            (error as? ToolFailure)?.message.contains("appears 2 times in f.swift") == true
        }
    }

    @Test("Refuses an oldString that isn't in the file")
    func missing() {
        #expect {
            try EditFileTool.apply("let c = 3", "let c = 4", to: text, path: "f.swift")
        } throws: { error in
            (error as? ToolFailure)?.message.contains("was not found in f.swift") == true
        }
    }

    @Test("Refuses empty and no-op edits", arguments: [("", "x"), ("let b = 2", "let b = 2")])
    func degenerate(_ old: String, _ new: String) {
        #expect(throws: ToolFailure.self) { try EditFileTool.apply(old, new, to: text, path: "f.swift") }
    }
}

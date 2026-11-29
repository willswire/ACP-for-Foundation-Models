import ACPWire
import Foundation
import FoundationModels

/// Replaces one exact span of an existing file, after the user approves the diff.
/// Reads and writes go through the client so they see and update unsaved buffers.
struct EditFileTool: Tool {
    let name = "edit_file"
    let description = """
        Edit an existing file by replacing oldString with newString. oldString must match \
        the file's text exactly, including whitespace and indentation, and must appear \
        exactly once; include surrounding lines to make it unique. Read the file first.
        """

    let context: ToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Path of the file, relative to the project root")
        var path: String
        @Guide(description: "The exact text to replace; must appear exactly once in the file")
        var oldString: String
        @Guide(description: "The text to replace it with")
        var newString: String
    }

    static let rejectionMessage =
        "The user rejected this edit. The file is unchanged. Do not retry this edit or try another version of it; tell the user and ask what they would like instead."

    func call(arguments: Arguments) async throws -> String {
        let rawInput: JSONValue = [
            "path": .string(arguments.path),
            "oldString": .string(arguments.oldString),
            "newString": .string(arguments.newString),
        ]
        let location: ProjectRoot.Location
        do {
            location = try context.root.resolve(arguments.path)
        } catch {
            return try await context.run(tool: name, title: "Edit \(arguments.path)", kind: .edit, rawInput: rawInput) {
                throw error
            }
        }

        return try await context.run(
            tool: name,
            title: "Edit \(location.relative)",
            kind: .edit,
            locations: [ToolCallLocation(path: location.absolute)],
            rawInput: rawInput,
            startsImmediately: false
        ) { call in
            let original = try await context.client.readTextFile(ReadTextFileRequest(sessionId: context.session, path: location.absolute))
            let edit = try Self.apply(arguments.oldString, arguments.newString, to: original, path: location.relative)
            let diff = [ToolCallContent.diff(Diff(path: location.absolute, oldText: original, newText: edit.newText))]
            let editLocation = [ToolCallLocation(path: location.absolute, line: edit.firstLine)]
            await call.show(diff, locations: editLocation)

            guard try await call.requestPermission(showing: diff) == .allowed else {
                return ToolResult(text: Self.rejectionMessage, display: diff, status: .failed)
            }
            await call.start()
            try Task.checkCancellation()
            try await context.client.writeTextFile(WriteTextFileRequest(sessionId: context.session, path: location.absolute, content: edit.newText))
            let lines = edit.firstLine == edit.lastLine ? "line \(edit.firstLine)" : "lines \(edit.firstLine)–\(edit.lastLine)"
            return ToolResult(text: "Edited \(location.relative) (\(lines) now hold the new text).", display: diff, locations: editLocation)
        }
    }

    struct Edit {
        var newText: String
        /// 1-based lines the replacement occupies in the new text.
        var firstLine: Int
        var lastLine: Int
    }

    /// Replaces the single occurrence of `oldString`, or explains why it can't.
    static func apply(_ oldString: String, _ newString: String, to text: String, path: String) throws(ToolFailure) -> Edit {
        guard !oldString.isEmpty else {
            throw ToolFailure("oldString is empty. To create a new file use write_file; to edit, pass the exact text to replace.")
        }
        guard oldString != newString else {
            throw ToolFailure("oldString and newString are identical, so there's nothing to change.")
        }
        let matches = text.ranges(of: oldString)
        guard let match = matches.first else {
            throw ToolFailure(
                "oldString was not found in \(path). It must match the file exactly, including whitespace and indentation. Read the file again and copy the text you want to replace."
            )
        }
        guard matches.count == 1 else {
            throw ToolFailure("oldString appears \(matches.count) times in \(path). Include more surrounding lines so it matches exactly once.")
        }
        let newText = text.replacingCharacters(in: match, with: newString)
        let firstLine = text[..<match.lowerBound].count(where: { $0 == "\n" }) + 1
        let lastLine = firstLine + max(newString.count(where: { $0 == "\n" }) - (newString.hasSuffix("\n") ? 1 : 0), 0)
        return Edit(newText: newText, firstLine: firstLine, lastLine: lastLine)
    }
}

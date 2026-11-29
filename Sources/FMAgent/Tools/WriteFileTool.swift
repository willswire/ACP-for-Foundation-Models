import ACPWire
import Foundation
import FoundationModels

/// Creates a new file, after the user approves it. Refuses to overwrite.
struct WriteFileTool: Tool {
    let name = "write_file"
    let description = """
        Create a new file with the given content. Fails if the file already exists; \
        use edit_file to change existing files.
        """

    let context: ToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Path of the new file, relative to the project root")
        var path: String
        @Guide(description: "The complete content of the new file")
        var content: String
    }

    func call(arguments: Arguments) async throws -> String {
        let rawInput: JSONValue = ["path": .string(arguments.path), "content": .string(arguments.content)]
        let location: ProjectRoot.Location
        do {
            location = try context.root.resolve(arguments.path)
        } catch {
            return try await context.run(tool: name, title: "Create \(arguments.path)", kind: .edit, rawInput: rawInput) {
                throw error
            }
        }

        return try await context.run(
            tool: name,
            title: "Create \(location.relative)",
            kind: .edit,
            locations: [ToolCallLocation(path: location.absolute)],
            rawInput: rawInput,
            startsImmediately: false
        ) { call in
            let path = location.url.path(percentEncoded: false)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
                throw ToolFailure(
                    isDirectory.boolValue
                        ? "\(location.relative) is a directory."
                        : "\(location.relative) already exists, and write_file never overwrites files. Tell the user it exists and ask how they want to proceed; don't replace its contents some other way."
                )
            }
            let diff = [ToolCallContent.diff(Diff(path: location.absolute, oldText: nil, newText: arguments.content))]
            await call.show(diff)

            guard try await call.requestPermission(showing: diff) == .allowed else {
                return ToolResult(text: "The user rejected creating this file. Do not retry; tell the user and ask what they would like instead.", display: diff, status: .failed)
            }
            await call.start()
            try Task.checkCancellation()
            // Re-check: the file may have appeared while the user was deciding.
            guard !FileManager.default.fileExists(atPath: path) else {
                throw ToolFailure("\(location.relative) was created by something else while waiting for approval; not overwriting it.")
            }
            try FileManager.default.createDirectory(at: location.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await context.client.writeTextFile(WriteTextFileRequest(sessionId: context.session, path: location.absolute, content: arguments.content))
            let lineCount = arguments.content.lines.count
            return ToolResult(text: "Created \(location.relative) (\(lineCount) lines).", display: diff)
        }
    }
}

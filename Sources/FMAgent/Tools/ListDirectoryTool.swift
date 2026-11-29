import ACPWire
import Foundation
import FoundationModels

/// Lists one directory level from disk.
struct ListDirectoryTool: Tool {
    let name = "list_directory"
    let description = """
        List the files and folders in a project directory (one level). Folders end with "/".
        """

    let context: ToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Directory path relative to the project root. Use \".\" for the root.")
        var path: String?
    }

    /// Never worth showing to the model.
    static let ignoredNames: Set<String> = [".git", ".DS_Store"]

    func call(arguments: Arguments) async throws -> String {
        let rawInput: JSONValue = arguments.path.map { ["path": .string($0)] } ?? [:]
        let location: ProjectRoot.Location
        do {
            location = try context.root.resolve(arguments.path)
        } catch {
            return try await context.run(tool: name, title: "List \(arguments.path ?? ".")", kind: .read, rawInput: rawInput) {
                throw error
            }
        }

        return try await context.run(
            tool: name,
            title: location.relative == "." ? "List project root" : "List \(location.relative)/",
            kind: .read,
            locations: [ToolCallLocation(path: location.absolute)],
            rawInput: rawInput
        ) {
            try context.root.requireDiskAccess()
            return try Self.list(location, cap: context.outputCap.current)
        }
    }

    static func list(_ location: ProjectRoot.Location, cap: OutputCap = .standard) throws -> ToolResult {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: location.url.path(percentEncoded: false), isDirectory: &isDirectory) else {
            throw ToolFailure("\(location.relative) does not exist.")
        }
        guard isDirectory.boolValue else {
            throw ToolFailure("\(location.relative) is a file, not a directory. Use read_file to read it.")
        }
        let urls = try FileManager.default.contentsOfDirectory(
            at: location.url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )
        let entries =
            urls
            .filter { !ignoredNames.contains($0.lastPathComponent) }
            .map { url -> String in
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                return url.lastPathComponent + (isDirectory ? "/" : "")
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        let name = location.relative == "." ? "Project root" : location.relative + "/"
        guard !entries.isEmpty else {
            return ToolResult(text: "\(name) is empty.", display: nil)
        }
        let (kept, dropped) = cap.fit(entries)
        var text = "\(name) (\(entries.count) entries):\n" + kept.joined(separator: "\n")
        if dropped > 0 {
            text += "\n[truncated: \(dropped) more lines]"
        }
        return ToolResult(text: text, display: [.content(.text(text))])
    }
}

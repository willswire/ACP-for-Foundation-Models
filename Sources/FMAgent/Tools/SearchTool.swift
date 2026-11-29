import ACPWire
import Foundation
import FoundationModels

/// Searches file contents on disk for a substring or regular expression.
struct SearchTool: Tool {
    let name = "search"
    let description = """
        Search the project's files for text. Returns matching lines as path:line: text. \
        Matching ignores case unless the query has uppercase letters.
        """

    let context: ToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Text to search for, or a regular expression if isRegex is true")
        var query: String
        @Guide(description: "Directory to search, relative to the project root. Defaults to the whole project.")
        var path: String?
        @Guide(description: "Treat query as a regular expression. Defaults to false.")
        var isRegex: Bool?
    }

    /// Directories never searched (hidden directories are skipped too).
    static let skippedDirectories: Set<String> = [".git", ".build", "node_modules", "DerivedData"]
    /// Files larger than this are skipped.
    static let maxFileSize = 1_000_000
    /// Stop scanning after this many matches; the count reported is then a lower bound.
    static let maxMatches = 2_000
    /// Long matching lines are shortened to this many characters.
    static let maxLineLength = 200

    func call(arguments: Arguments) async throws -> String {
        var rawInput: [String: JSONValue] = ["query": .string(arguments.query)]
        if let path = arguments.path { rawInput["path"] = .string(path) }
        if let isRegex = arguments.isRegex { rawInput["isRegex"] = .bool(isRegex) }
        let title = "Search for “\(arguments.query)”" + (arguments.path.map { " in \($0)" } ?? "")

        let location: ProjectRoot.Location
        do {
            location = try context.root.resolve(arguments.path)
        } catch {
            return try await context.run(tool: name, title: title, kind: .search, rawInput: .object(rawInput)) {
                throw error
            }
        }

        return try await context.run(
            tool: name,
            title: title,
            kind: .search,
            locations: [ToolCallLocation(path: location.absolute)],
            rawInput: .object(rawInput)
        ) {
            try context.root.requireDiskAccess()
            let matcher = try Matcher(query: arguments.query, isRegex: arguments.isRegex ?? false)
            return try Self.search(location, matcher: matcher, cap: context.outputCap.current)
        }
    }

    struct Matcher {
        private let regex: Regex<AnyRegexOutput>?
        private let needle: String
        private let ignoresCase: Bool

        init(query: String, isRegex: Bool) throws(ToolFailure) {
            guard !query.isEmpty else {
                throw ToolFailure("The search query is empty.")
            }
            // Smart case: an uppercase letter in the query makes the search case-sensitive.
            ignoresCase = query == query.lowercased()
            needle = ignoresCase ? query.lowercased() : query
            if isRegex {
                do {
                    let regex = try Regex(query)
                    self.regex = ignoresCase ? regex.ignoresCase() : regex
                } catch {
                    throw ToolFailure("“\(query)” is not a valid regular expression: \(error.localizedDescription)")
                }
            } else {
                regex = nil
            }
        }

        func matches(_ line: Substring) -> Bool {
            if let regex {
                return (try? regex.firstMatch(in: line)) != nil
            }
            return (ignoresCase ? line.lowercased() : String(line)).contains(needle)
        }
    }

    static func search(_ location: ProjectRoot.Location, matcher: Matcher, cap: OutputCap = .standard) throws -> ToolResult {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: location.url.path(percentEncoded: false), isDirectory: &isDirectory) else {
            throw ToolFailure("\(location.relative) does not exist.")
        }

        var matches: [String] = []
        var locations: [ToolCallLocation] = []
        var matchedFiles = 0
        var hitLimit = false
        for file in files(under: location.url, isDirectory: isDirectory.boolValue) {
            try Task.checkCancellation()
            guard let text = readText(file) else { continue }
            let inside = isDirectory.boolValue ? pathInside(location, of: file) : nil
            let relative = inside.map { location.relative == "." ? $0 : location.relative + "/" + $0 } ?? location.relative
            let absolute = inside.map { location.absolute + "/" + $0 } ?? location.absolute
            var fileMatched = false
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where matcher.matches(line) {
                var shown = line.trimmingCharacters(in: .whitespaces)
                if shown.count > maxLineLength {
                    shown = String(shown.prefix(maxLineLength)) + "…"
                }
                matches.append("\(relative):\(index + 1): \(shown)")
                if locations.count < 20 {
                    locations.append(ToolCallLocation(path: absolute, line: index + 1))
                }
                fileMatched = true
                if matches.count >= maxMatches {
                    hitLimit = true
                    break
                }
            }
            if fileMatched { matchedFiles += 1 }
            if hitLimit { break }
        }

        let scope = location.relative == "." ? "the project" : location.relative
        guard !matches.isEmpty else {
            return ToolResult(text: "No matches in \(scope).", display: [.content(.text("No matches"))])
        }
        let (kept, dropped) = cap.fit(matches)
        let countLabel = hitLimit ? "\(matches.count)+" : "\(matches.count)"
        var text = "\(countLabel) matches in \(matchedFiles) files in \(scope):\n" + kept.joined(separator: "\n")
        if dropped > 0 || hitLimit {
            text += "\n[truncated: \(dropped)\(hitLimit ? "+" : "") more lines. Narrow the search with path or a more specific query.]"
        }
        return ToolResult(text: text, display: [.content(.text(text))], locations: locations)
    }

    /// Regular files under `url`, skipping hidden and build directories.
    private static func files(under url: URL, isDirectory: Bool) -> [URL] {
        guard isDirectory else { return [url] }
        guard
            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
        else { return [] }
        var files: [URL] = []
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            if values?.isDirectory == true {
                if skippedDirectories.contains(file.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true, (values?.fileSize ?? 0) <= maxFileSize else { continue }
            files.append(file)
        }
        return files.sorted { $0.path < $1.path }
    }

    /// The file as UTF-8 text, or `nil` if it looks binary or isn't UTF-8.
    private static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.prefix(8_000).contains(0) { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// `file`'s path relative to the searched directory.
    private static func pathInside(_ location: ProjectRoot.Location, of file: URL) -> String {
        let base = location.url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false).trimmingTrailingSlash
        let path = file.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : file.lastPathComponent
    }
}

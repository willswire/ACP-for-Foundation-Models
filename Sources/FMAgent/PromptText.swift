import ACPWire
import Foundation

/// Flattens an ACP prompt (text plus embedded context) into one model prompt string.
enum PromptText {
    static func make(from blocks: [ContentBlock]) -> String {
        blocks.compactMap { block -> String? in
            switch block {
            case .text(let text):
                return text
            case .resource(let resource):
                switch resource.resource {
                case .text(let uri, let text, _):
                    return """
                        <context uri="\(uri)">
                        \(text)
                        </context>
                        """
                case .blob(let uri, _, _):
                    return "[Attached binary file \(uri) — not readable as text]"
                }
            case .resourceLink(let link):
                return "[Referenced file: \(link.name) (\(link.uri))]"
            case .unsupported(let type):
                return "[An attachment of type \(type) was omitted; this agent accepts text only]"
            }
        }.joined(separator: "\n\n")
    }
}

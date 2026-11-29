import Foundation

// ACP v1 message types — exactly the surface fm-acp uses.
// Field names follow the v1 schema (schema.json, release schema-v1.35.0).
// Decoders tolerate missing optional fields and ignore unknown ones.

public struct SessionID: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    public var description: String { rawValue }
}

public struct ToolCallID: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    public var description: String { rawValue }
}

public struct Implementation: Sendable, Hashable, Codable {
    public var name: String
    public var title: String?
    public var version: String

    public init(name: String, title: String? = nil, version: String) {
        self.name = name
        self.title = title
        self.version = version
    }
}

// MARK: - initialize

public struct InitializeRequest: Sendable, Hashable, Decodable {
    public var protocolVersion: Int
    public var clientCapabilities: ClientCapabilities
    public var clientInfo: Implementation?

    public init(protocolVersion: Int, clientCapabilities: ClientCapabilities = .init(), clientInfo: Implementation? = nil) {
        self.protocolVersion = protocolVersion
        self.clientCapabilities = clientCapabilities
        self.clientInfo = clientInfo
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        protocolVersion = try container.decode(Int.self, forKey: .protocolVersion)
        clientCapabilities = (try? container.decodeIfPresent(ClientCapabilities.self, forKey: .clientCapabilities)) ?? .init()
        clientInfo = try? container.decodeIfPresent(Implementation.self, forKey: .clientInfo)
    }

    enum CodingKeys: String, CodingKey {
        case protocolVersion, clientCapabilities, clientInfo
    }
}

public struct ClientCapabilities: Sendable, Hashable, Decodable {
    public var fs: FileSystemCapabilities
    public var terminal: Bool
    /// `session.compaction` was advertised (any non-null value): the client renders
    /// `compaction_update`s itself.
    public var compaction: Bool

    public init(fs: FileSystemCapabilities = .init(), terminal: Bool = false, compaction: Bool = false) {
        self.fs = fs
        self.terminal = terminal
        self.compaction = compaction
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fs = (try? container.decodeIfPresent(FileSystemCapabilities.self, forKey: .fs)) ?? .init()
        terminal = (try? container.decodeIfPresent(Bool.self, forKey: .terminal)) ?? false
        let session = try? container.decodeIfPresent(JSONValue.self, forKey: .session)
        compaction = session?["compaction"].map { $0 != .null } ?? false
    }

    enum CodingKeys: String, CodingKey {
        case fs, terminal, session
    }
}

public struct FileSystemCapabilities: Sendable, Hashable, Decodable {
    public var readTextFile: Bool
    public var writeTextFile: Bool

    public init(readTextFile: Bool = false, writeTextFile: Bool = false) {
        self.readTextFile = readTextFile
        self.writeTextFile = writeTextFile
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        readTextFile = (try? container.decodeIfPresent(Bool.self, forKey: .readTextFile)) ?? false
        writeTextFile = (try? container.decodeIfPresent(Bool.self, forKey: .writeTextFile)) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case readTextFile, writeTextFile
    }
}

public struct InitializeResponse: Sendable, Hashable, Encodable {
    public var protocolVersion: Int
    public var agentCapabilities: AgentCapabilities
    public var authMethods: [AuthMethod]
    public var agentInfo: Implementation?

    public init(protocolVersion: Int, agentCapabilities: AgentCapabilities, authMethods: [AuthMethod], agentInfo: Implementation? = nil) {
        self.protocolVersion = protocolVersion
        self.agentCapabilities = agentCapabilities
        self.authMethods = authMethods
        self.agentInfo = agentInfo
    }
}

public struct AgentCapabilities: Sendable, Hashable, Encodable {
    public var loadSession: Bool
    public var promptCapabilities: PromptCapabilities
    public var sessionCapabilities: SessionCapabilities

    public init(loadSession: Bool = false, promptCapabilities: PromptCapabilities = .init(), sessionCapabilities: SessionCapabilities = .init()) {
        self.loadSession = loadSession
        self.promptCapabilities = promptCapabilities
        self.sessionCapabilities = sessionCapabilities
    }
}

/// Optional session methods. Each is `{}` when supported and omitted when not.
public struct SessionCapabilities: Sendable, Hashable, Encodable {
    public var resume: EmptyObject?
    public var close: EmptyObject?

    public init(resume: Bool = false, close: Bool = false) {
        self.resume = resume ? EmptyObject() : nil
        self.close = close ? EmptyObject() : nil
    }
}

public struct PromptCapabilities: Sendable, Hashable, Encodable {
    public var image: Bool
    public var audio: Bool
    public var embeddedContext: Bool

    public init(image: Bool = false, audio: Bool = false, embeddedContext: Bool = false) {
        self.image = image
        self.audio = audio
        self.embeddedContext = embeddedContext
    }
}

/// An `agent`-type auth method: the agent handles authentication itself.
/// `type` is optional in ACP (absent means `agent`), but the ACP Registry's auth
/// check looks for it, so it's always sent.
public struct AuthMethod: Sendable, Hashable, Encodable {
    public var id: String
    public var name: String
    public var description: String?

    public init(id: String, name: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("agent", forKey: .type)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(description, forKey: .description)
    }

    enum CodingKeys: String, CodingKey {
        case type, id, name, description
    }
}

// MARK: - authenticate

public struct AuthenticateRequest: Sendable, Hashable, Decodable {
    public var methodId: String

    public init(methodId: String) {
        self.methodId = methodId
    }
}

// MARK: - session/new

public struct NewSessionRequest: Sendable, Hashable, Decodable {
    public var cwd: String
    /// Ignored by fm-acp (no MCP support); kept opaque.
    public var mcpServers: [JSONValue]

    public init(cwd: String, mcpServers: [JSONValue] = []) {
        self.cwd = cwd
        self.mcpServers = mcpServers
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cwd = try container.decode(String.self, forKey: .cwd)
        mcpServers = try container.decodeIfPresent([JSONValue].self, forKey: .mcpServers) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case cwd, mcpServers
    }
}

public struct NewSessionResponse: Sendable, Hashable, Encodable {
    public var sessionId: SessionID
    public var modes: SessionModeState?
    public var configOptions: [SessionConfigOption]?

    public init(sessionId: SessionID, modes: SessionModeState? = nil, configOptions: [SessionConfigOption]? = nil) {
        self.sessionId = sessionId
        self.modes = modes
        self.configOptions = configOptions
    }
}

// MARK: - session/load, session/resume, session/close

/// Reopens a session the client already shows. Unlike `session/load`, the agent
/// restores its own state without replaying the conversation.
public struct ResumeSessionRequest: Sendable, Hashable, Decodable {
    public var sessionId: SessionID
    public var cwd: String

    public init(sessionId: SessionID, cwd: String) {
        self.sessionId = sessionId
        self.cwd = cwd
    }
}

/// Reopens a session and replays its conversation as `session/update`s before
/// responding. Only sent if `initialize` advertised `loadSession`.
public struct LoadSessionRequest: Sendable, Hashable, Decodable {
    public var sessionId: SessionID
    public var cwd: String

    public init(sessionId: SessionID, cwd: String) {
        self.sessionId = sessionId
        self.cwd = cwd
    }
}

public struct LoadSessionResponse: Sendable, Hashable, Encodable {
    public var modes: SessionModeState?
    public var configOptions: [SessionConfigOption]?

    public init(modes: SessionModeState? = nil, configOptions: [SessionConfigOption]? = nil) {
        self.modes = modes
        self.configOptions = configOptions
    }
}

public struct ResumeSessionResponse: Sendable, Hashable, Encodable {
    public var modes: SessionModeState?
    public var configOptions: [SessionConfigOption]?

    public init(modes: SessionModeState? = nil, configOptions: [SessionConfigOption]? = nil) {
        self.modes = modes
        self.configOptions = configOptions
    }
}

public struct CloseSessionRequest: Sendable, Hashable, Decodable {
    public var sessionId: SessionID

    public init(sessionId: SessionID) {
        self.sessionId = sessionId
    }
}

public struct SessionModeState: Sendable, Hashable, Encodable {
    public var currentModeId: String
    public var availableModes: [SessionMode]

    public init(currentModeId: String, availableModes: [SessionMode]) {
        self.currentModeId = currentModeId
        self.availableModes = availableModes
    }
}

public struct SessionMode: Sendable, Hashable, Encodable {
    public var id: String
    public var name: String
    public var description: String?

    public init(id: String, name: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
    }
}

// MARK: - session/set_mode

public struct SetSessionModeRequest: Sendable, Hashable, Decodable {
    public var sessionId: SessionID
    public var modeId: String

    public init(sessionId: SessionID, modeId: String) {
        self.sessionId = sessionId
        self.modeId = modeId
    }
}

// MARK: - Session config options

/// A setting the client shows as a picker (e.g. the model). Only `select` options:
/// boolean ones need a client capability fm-acp doesn't use.
public struct SessionConfigOption: Sendable, Hashable, Encodable {
    public var id: String
    public var name: String
    public var description: String?
    /// A hint for where the client puts the picker: `mode`, `model`, `thought_level`…
    public var category: String?
    public var currentValue: String
    public var options: [SessionConfigSelectOption]

    public init(id: String, name: String, description: String? = nil, category: String? = nil, currentValue: String, options: [SessionConfigSelectOption]) {
        self.id = id
        self.name = name
        self.description = description
        self.category = category
        self.currentValue = currentValue
        self.options = options
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(category, forKey: .category)
        try container.encode("select", forKey: .type)
        try container.encode(currentValue, forKey: .currentValue)
        try container.encode(options, forKey: .options)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, description, category, type, currentValue, options
    }
}

public struct SessionConfigSelectOption: Sendable, Hashable, Encodable {
    public var value: String
    public var name: String
    public var description: String?

    public init(value: String, name: String, description: String? = nil) {
        self.value = value
        self.name = name
        self.description = description
    }
}

/// `session/set_config_option` with a select value (boolean values aren't used).
public struct SetSessionConfigOptionRequest: Sendable, Hashable, Decodable {
    public var sessionId: SessionID
    public var configId: String
    public var value: String

    public init(sessionId: SessionID, configId: String, value: String) {
        self.sessionId = sessionId
        self.configId = configId
        self.value = value
    }
}

/// Every option with its current value, not only the one that changed.
public struct SetSessionConfigOptionResponse: Sendable, Hashable, Encodable {
    public var configOptions: [SessionConfigOption]

    public init(configOptions: [SessionConfigOption]) {
        self.configOptions = configOptions
    }
}

// MARK: - session/prompt

public struct PromptRequest: Sendable, Hashable, Decodable {
    public var sessionId: SessionID
    public var prompt: [ContentBlock]

    public init(sessionId: SessionID, prompt: [ContentBlock]) {
        self.sessionId = sessionId
        self.prompt = prompt
    }
}

public struct PromptResponse: Sendable, Hashable, Encodable {
    public var stopReason: StopReason

    public init(stopReason: StopReason) {
        self.stopReason = stopReason
    }
}

public enum StopReason: String, Sendable, Hashable, Codable {
    case endTurn = "end_turn"
    case maxTokens = "max_tokens"
    case maxTurnRequests = "max_turn_requests"
    case refusal
    case cancelled
}

// MARK: - session/cancel

public struct CancelNotification: Sendable, Hashable, Decodable {
    public var sessionId: SessionID

    public init(sessionId: SessionID) {
        self.sessionId = sessionId
    }
}

// MARK: - Content

public enum ContentBlock: Sendable, Hashable, Codable {
    case text(String)
    case resourceLink(ResourceLink)
    case resource(EmbeddedResource)
    /// A block type fm-acp doesn't accept (`image`, `audio`, or anything newer).
    case unsupported(type: String)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "text": self = .text(try container.decode(String.self, forKey: .text))
        case "resource_link": self = .resourceLink(try ResourceLink(from: decoder))
        case "resource": self = .resource(try EmbeddedResource(from: decoder))
        default: self = .unsupported(type: type)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case .resourceLink(let link):
            try container.encode("resource_link", forKey: .type)
            try link.encode(to: encoder)
        case .resource(let resource):
            try container.encode("resource", forKey: .type)
            try resource.encode(to: encoder)
        case .unsupported(let type):
            try container.encode(type, forKey: .type)
        }
    }

    enum CodingKeys: String, CodingKey {
        case type, text
    }
}

public struct ResourceLink: Sendable, Hashable, Codable {
    public var uri: String
    public var name: String
    public var title: String?
    public var mimeType: String?
    public var size: Int?

    public init(uri: String, name: String, title: String? = nil, mimeType: String? = nil, size: Int? = nil) {
        self.uri = uri
        self.name = name
        self.title = title
        self.mimeType = mimeType
        self.size = size
    }
}

public struct EmbeddedResource: Sendable, Hashable, Codable {
    public var resource: Contents

    public init(resource: Contents) {
        self.resource = resource
    }

    public enum Contents: Sendable, Hashable, Codable {
        case text(uri: String, text: String, mimeType: String?)
        case blob(uri: String, blob: String, mimeType: String?)

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let uri = try container.decode(String.self, forKey: .uri)
            let mimeType = try? container.decodeIfPresent(String.self, forKey: .mimeType)
            if let text = try container.decodeIfPresent(String.self, forKey: .text) {
                self = .text(uri: uri, text: text, mimeType: mimeType)
            } else {
                self = .blob(uri: uri, blob: try container.decode(String.self, forKey: .blob), mimeType: mimeType)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .text(let uri, let text, let mimeType):
                try container.encode(uri, forKey: .uri)
                try container.encode(text, forKey: .text)
                try container.encodeIfPresent(mimeType, forKey: .mimeType)
            case .blob(let uri, let blob, let mimeType):
                try container.encode(uri, forKey: .uri)
                try container.encode(blob, forKey: .blob)
                try container.encodeIfPresent(mimeType, forKey: .mimeType)
            }
        }

        enum CodingKeys: String, CodingKey {
            case uri, text, blob, mimeType
        }
    }
}

// MARK: - session/update

public enum SessionUpdate: Sendable, Hashable, Encodable {
    /// Only sent when replaying history (`session/load`); live prompts come from the client.
    case userMessageChunk(ContentBlock)
    case agentMessageChunk(ContentBlock)
    case agentThoughtChunk(ContentBlock)
    case toolCall(ToolCall)
    case toolCallUpdate(ToolCallUpdate)
    case currentModeUpdate(currentModeId: String)
    /// Every config option with its current value.
    case configOptionUpdate([SessionConfigOption])
    /// Only valid when the client advertised `session.compaction`. Later updates with the
    /// same ID patch the first; `summary` and `error` are omitted when `nil`.
    case compactionUpdate(compactionId: String, status: CompactionStatus, summary: [ContentBlock]? = nil, error: String? = nil)
    /// Tokens in the context now (`used`) out of the context window (`size`).
    case usageUpdate(used: Int, size: Int)
    /// An update encoded earlier (e.g. saved for `session/load`), sent exactly as it was.
    case recorded(JSONValue)

    public func encode(to encoder: any Encoder) throws {
        if case .recorded(let json) = self {
            try json.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .recorded:
            break
        case .userMessageChunk(let content):
            try container.encode("user_message_chunk", forKey: .sessionUpdate)
            try container.encode(content, forKey: .content)
        case .agentMessageChunk(let content):
            try container.encode("agent_message_chunk", forKey: .sessionUpdate)
            try container.encode(content, forKey: .content)
        case .agentThoughtChunk(let content):
            try container.encode("agent_thought_chunk", forKey: .sessionUpdate)
            try container.encode(content, forKey: .content)
        case .toolCall(let toolCall):
            try container.encode("tool_call", forKey: .sessionUpdate)
            try toolCall.encode(to: encoder)
        case .toolCallUpdate(let update):
            try container.encode("tool_call_update", forKey: .sessionUpdate)
            try update.encode(to: encoder)
        case .currentModeUpdate(let modeID):
            try container.encode("current_mode_update", forKey: .sessionUpdate)
            try container.encode(modeID, forKey: .currentModeId)
        case .configOptionUpdate(let options):
            try container.encode("config_option_update", forKey: .sessionUpdate)
            try container.encode(options, forKey: .configOptions)
        case .compactionUpdate(let compactionID, let status, let summary, let error):
            try container.encode("compaction_update", forKey: .sessionUpdate)
            try container.encode(compactionID, forKey: .compactionId)
            try container.encode(status, forKey: .status)
            try container.encodeIfPresent(summary, forKey: .summary)
            try container.encodeIfPresent(error, forKey: .error)
        case .usageUpdate(let used, let size):
            try container.encode("usage_update", forKey: .sessionUpdate)
            try container.encode(used, forKey: .used)
            try container.encode(size, forKey: .size)
        }
    }

    enum CodingKeys: String, CodingKey {
        case sessionUpdate, content, currentModeId, configOptions, compactionId, status, summary, error, used, size
    }
}

public enum CompactionStatus: String, Sendable, Hashable, Codable {
    case inProgress = "in_progress"
    case completed
    case failed
    case cancelled
}

struct SessionNotification: Encodable {
    var sessionId: SessionID
    var update: SessionUpdate
}

// MARK: - Tool calls

public enum ToolKind: String, Sendable, Hashable, Codable {
    case read, edit, delete, move, search, execute, think, fetch
    case switchMode = "switch_mode"
    case other
}

public enum ToolCallStatus: String, Sendable, Hashable, Codable {
    case pending
    case inProgress = "in_progress"
    case completed
    case failed
}

public struct ToolCallLocation: Sendable, Hashable, Codable {
    public var path: String
    /// 1-based line number.
    public var line: Int?

    public init(path: String, line: Int? = nil) {
        self.path = path
        self.line = line
    }
}

public struct Diff: Sendable, Hashable, Codable {
    public var path: String
    /// `nil` for a new file; always encoded (as `null`) so the client knows.
    public var oldText: String?
    public var newText: String

    public init(path: String, oldText: String?, newText: String) {
        self.path = path
        self.oldText = oldText
        self.newText = newText
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(oldText, forKey: .oldText)
        try container.encode(newText, forKey: .newText)
    }

    enum CodingKeys: String, CodingKey {
        case path, oldText, newText
    }
}

public enum ToolCallContent: Sendable, Hashable, Encodable {
    case content(ContentBlock)
    case diff(Diff)
    /// A terminal from `terminal/create`; the client shows its live output, and keeps
    /// showing it after release.
    case terminal(TerminalID)

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .content(let block):
            try container.encode("content", forKey: .type)
            try container.encode(block, forKey: .content)
        case .diff(let diff):
            try container.encode("diff", forKey: .type)
            try diff.encode(to: encoder)
        case .terminal(let id):
            try container.encode("terminal", forKey: .type)
            try container.encode(id, forKey: .terminalId)
        }
    }

    enum CodingKeys: String, CodingKey {
        case type, content, terminalId
    }
}

public struct ToolCall: Sendable, Hashable, Encodable {
    public var toolCallId: ToolCallID
    public var title: String
    public var kind: ToolKind?
    public var status: ToolCallStatus?
    public var content: [ToolCallContent]?
    public var locations: [ToolCallLocation]?
    public var rawInput: JSONValue?

    public init(
        toolCallId: ToolCallID,
        title: String,
        kind: ToolKind? = nil,
        status: ToolCallStatus? = nil,
        content: [ToolCallContent]? = nil,
        locations: [ToolCallLocation]? = nil,
        rawInput: JSONValue? = nil
    ) {
        self.toolCallId = toolCallId
        self.title = title
        self.kind = kind
        self.status = status
        self.content = content
        self.locations = locations
        self.rawInput = rawInput
    }
}

/// Only the fields that changed; `nil` fields are omitted. `content` replaces the whole array.
public struct ToolCallUpdate: Sendable, Hashable, Encodable {
    public var toolCallId: ToolCallID
    public var title: String?
    public var kind: ToolKind?
    public var status: ToolCallStatus?
    public var content: [ToolCallContent]?
    public var locations: [ToolCallLocation]?
    public var rawInput: JSONValue?
    public var rawOutput: JSONValue?

    public init(
        toolCallId: ToolCallID,
        title: String? = nil,
        kind: ToolKind? = nil,
        status: ToolCallStatus? = nil,
        content: [ToolCallContent]? = nil,
        locations: [ToolCallLocation]? = nil,
        rawInput: JSONValue? = nil,
        rawOutput: JSONValue? = nil
    ) {
        self.toolCallId = toolCallId
        self.title = title
        self.kind = kind
        self.status = status
        self.content = content
        self.locations = locations
        self.rawInput = rawInput
        self.rawOutput = rawOutput
    }
}

// MARK: - session/request_permission

public struct RequestPermissionRequest: Sendable, Hashable, Encodable {
    public var sessionId: SessionID
    public var toolCall: ToolCallUpdate
    public var options: [PermissionOption]

    public init(sessionId: SessionID, toolCall: ToolCallUpdate, options: [PermissionOption]) {
        self.sessionId = sessionId
        self.toolCall = toolCall
        self.options = options
    }
}

public struct PermissionOption: Sendable, Hashable, Encodable {
    public var optionId: String
    public var name: String
    public var kind: PermissionOptionKind

    public init(optionId: String, name: String, kind: PermissionOptionKind) {
        self.optionId = optionId
        self.name = name
        self.kind = kind
    }
}

public enum PermissionOptionKind: String, Sendable, Hashable, Codable {
    case allowOnce = "allow_once"
    case allowAlways = "allow_always"
    case rejectOnce = "reject_once"
    case rejectAlways = "reject_always"
}

public enum RequestPermissionOutcome: Sendable, Hashable, Decodable {
    case cancelled
    case selected(optionId: String)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .outcome) {
        case "cancelled": self = .cancelled
        case "selected": self = .selected(optionId: try container.decode(String.self, forKey: .optionId))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .outcome, in: container, debugDescription: "Unknown outcome \(other)")
        }
    }

    enum CodingKeys: String, CodingKey {
        case outcome, optionId
    }
}

struct RequestPermissionResponse: Decodable {
    var outcome: RequestPermissionOutcome
}

// MARK: - fs/read_text_file, fs/write_text_file

public struct ReadTextFileRequest: Sendable, Hashable, Encodable {
    public var sessionId: SessionID
    /// Absolute path.
    public var path: String
    /// 1-based line to start at.
    public var line: Int?
    /// Maximum number of lines to read.
    public var limit: Int?

    public init(sessionId: SessionID, path: String, line: Int? = nil, limit: Int? = nil) {
        self.sessionId = sessionId
        self.path = path
        self.line = line
        self.limit = limit
    }
}

struct ReadTextFileResponse: Decodable {
    var content: String
}

public struct WriteTextFileRequest: Sendable, Hashable, Encodable {
    public var sessionId: SessionID
    /// Absolute path.
    public var path: String
    public var content: String

    public init(sessionId: SessionID, path: String, content: String) {
        self.sessionId = sessionId
        self.path = path
        self.content = content
    }
}

// MARK: - terminal/*

public struct TerminalID: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    public var description: String { rawValue }
}

/// `terminal/create`: the client starts `command` with `args` and returns at once.
public struct CreateTerminalRequest: Sendable, Hashable, Encodable {
    public var sessionId: SessionID
    public var command: String
    public var args: [String]
    /// Absolute path.
    public var cwd: String?
    /// The client keeps at most this many bytes of output, dropping the oldest.
    public var outputByteLimit: Int?

    public init(sessionId: SessionID, command: String, args: [String] = [], cwd: String? = nil, outputByteLimit: Int? = nil) {
        self.sessionId = sessionId
        self.command = command
        self.args = args
        self.cwd = cwd
        self.outputByteLimit = outputByteLimit
    }
}

struct CreateTerminalResponse: Decodable {
    var terminalId: TerminalID
}

/// The params of `terminal/output`, `terminal/wait_for_exit`, `terminal/kill`, and `terminal/release`.
public struct TerminalRequest: Sendable, Hashable, Encodable {
    public var sessionId: SessionID
    public var terminalId: TerminalID

    public init(sessionId: SessionID, terminalId: TerminalID) {
        self.sessionId = sessionId
        self.terminalId = terminalId
    }
}

/// How a terminal's command ended: an exit code, or the signal that killed it.
public struct TerminalExitStatus: Sendable, Hashable, Codable {
    public var exitCode: Int?
    public var signal: String?

    public init(exitCode: Int? = nil, signal: String? = nil) {
        self.exitCode = exitCode
        self.signal = signal
    }
}

public struct TerminalOutput: Sendable, Hashable, Decodable {
    public var output: String
    /// The client dropped earlier output to stay under `outputByteLimit`.
    public var truncated: Bool
    /// `nil` while the command is still running.
    public var exitStatus: TerminalExitStatus?

    public init(output: String, truncated: Bool = false, exitStatus: TerminalExitStatus? = nil) {
        self.output = output
        self.truncated = truncated
        self.exitStatus = exitStatus
    }
}

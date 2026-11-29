import Foundation

/// A JSON-RPC request ID: an integer or a string.
public enum RequestID: Sendable, Hashable, Codable, CustomStringConvertible {
    case int(Int)
    case string(String)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .int(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        }
    }

    public var description: String {
        switch self {
        case .int(let value): String(value)
        case .string(let value): value
        }
    }
}

/// A JSON-RPC error object. Throw one from an `ACPAgent` method to send it as the response.
public struct ACPError: Error, Sendable, Hashable, Codable {
    public var code: Int
    public var message: String
    public var data: JSONValue?

    public init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    public static func parseError(_ message: String = "Parse error") -> ACPError {
        ACPError(code: -32700, message: message)
    }

    public static func invalidRequest(_ message: String = "Invalid request") -> ACPError {
        ACPError(code: -32600, message: message)
    }

    public static func methodNotFound(_ method: String) -> ACPError {
        ACPError(code: -32601, message: "Method not found: \(method)")
    }

    public static func invalidParams(_ message: String) -> ACPError {
        ACPError(code: -32602, message: "Invalid params: \(message)")
    }

    public static func internalError(_ message: String) -> ACPError {
        ACPError(code: -32603, message: message)
    }

    /// ACP's "Authentication required" error; Zed responds by showing the auth methods.
    public static func authRequired(_ message: String = "Authentication required") -> ACPError {
        ACPError(code: -32000, message: message)
    }
}

/// One decoded line from the peer.
enum IncomingMessage: Sendable {
    case request(id: RequestID, method: String, params: JSONValue?)
    case notification(method: String, params: JSONValue?)
    case response(id: RequestID, result: Result<JSONValue, ACPError>)

    /// Classifies a parsed JSON value as a JSON-RPC 2.0 message.
    /// Throws an `ACPError` (with the request ID, if one could be recovered) when it isn't one.
    static func classify(_ json: JSONValue) throws(InvalidMessage) -> IncomingMessage {
        guard case .object(let object) = json else {
            throw InvalidMessage(id: nil, error: .invalidRequest("Message is not a JSON object"))
        }
        let id: RequestID? =
            switch object["id"] {
            case .int(let value): .int(value)
            case .string(let value): .string(value)
            default: nil
            }
        guard object["jsonrpc"] == .string("2.0") else {
            throw InvalidMessage(id: id, error: .invalidRequest("Missing or unsupported \"jsonrpc\" version"))
        }
        let params = object["params"]
        if let methodValue = object["method"] {
            guard case .string(let method) = methodValue else {
                throw InvalidMessage(id: id, error: .invalidRequest("\"method\" must be a string"))
            }
            if let id {
                return .request(id: id, method: method, params: params)
            }
            if object["id"] != nil, object["id"] != .null {
                throw InvalidMessage(id: nil, error: .invalidRequest("\"id\" must be an integer or string"))
            }
            return .notification(method: method, params: params)
        }
        guard let id else {
            throw InvalidMessage(id: nil, error: .invalidRequest("Message has neither \"method\" nor \"id\""))
        }
        if let error = object["error"] {
            guard let decoded = try? error.decode(as: ACPError.self) else {
                throw InvalidMessage(id: nil, error: .invalidRequest("Malformed \"error\" object"))
            }
            return .response(id: id, result: .failure(decoded))
        }
        if let result = object["result"] {
            return .response(id: id, result: .success(result))
        }
        throw InvalidMessage(id: nil, error: .invalidRequest("Response has neither \"result\" nor \"error\""))
    }

    struct InvalidMessage: Error {
        var id: RequestID?
        var error: ACPError
    }
}

// MARK: - Outgoing envelopes

struct OutgoingRequest<Params: Encodable>: Encodable {
    let jsonrpc = "2.0"
    var id: RequestID
    var method: String
    var params: Params
}

struct OutgoingNotification<Params: Encodable>: Encodable {
    let jsonrpc = "2.0"
    var method: String
    var params: Params
}

struct OutgoingResult<Result: Encodable>: Encodable {
    let jsonrpc = "2.0"
    var id: RequestID
    var result: Result
}

struct OutgoingError: Encodable {
    let jsonrpc = "2.0"
    /// `nil` encodes as JSON `null`, as JSON-RPC requires when the request ID is unknown.
    var id: RequestID?
    var error: ACPError

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(jsonrpc, forKey: .jsonrpc)
        try container.encode(id, forKey: .id)
        try container.encode(error, forKey: .error)
    }

    enum CodingKeys: String, CodingKey {
        case jsonrpc, id, error
    }
}

/// An empty JSON object, for `{}` results and params.
public struct EmptyObject: Sendable, Codable, Hashable {
    public init() {}
}

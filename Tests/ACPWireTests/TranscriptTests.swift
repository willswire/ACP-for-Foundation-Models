import Foundation
import Testing

@testable import ACPWire

/// Replays each `Fixtures/*.jsonl` transcript against an `ACPConnection` driving
/// a `ScriptedAgent`, over real pipes.
///
/// Fixture lines are JSON objects with one key:
/// - `"send"`: a message written to the agent's stdin.
/// - `"sendRaw"`: a raw string written as one stdin line (for malformed input).
/// - `"expect"`: the next message the agent must write to stdout (compared as JSON).
/// - `"closeInput"`: closes the agent's stdin (later steps may only `expect`).
/// - `"comment"`: ignored.
@Suite("Transcripts")
struct TranscriptTests {
    static let fixtures = [
        "initialize",
        "session_new",
        "session_restore",
        "config_options",
        "prompt_chunks",
        "permission",
        "cancel",
        "malformed",
        "eof_pending",
    ]

    @Test("Replays fixture", arguments: fixtures)
    func replay(_ name: String) async throws {
        let steps = try Transcript.load(name)
        let stdin = Pipe()
        let stdout = Pipe()
        let connection = ACPConnection(
            input: stdin.fileHandleForReading,
            output: stdout.fileHandleForWriting
        ) { ScriptedAgent(client: $0) }
        let running = Task { try await connection.run() }
        let output = LineCollector(reading: stdout.fileHandleForReading)

        for (index, step) in steps.enumerated() {
            let location = "\(name).jsonl step \(index + 1)"
            switch step {
            case .send(let line):
                try stdin.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
            case .closeInput:
                try stdin.fileHandleForWriting.close()
            case .expect(let expected):
                guard let line = await output.next(timeout: .seconds(5)) else {
                    Issue.record("\(location): timed out waiting for \(expected)")
                    running.cancel()
                    return
                }
                let actual = try #require(try? JSONCoding.decoder.decode(JSONValue.self, from: Data(line.utf8)), "\(location): stdout line is not JSON: \(line)")
                #expect(Transcript.isJSONRPC(actual), "\(location): not a JSON-RPC 2.0 message: \(line)")
                #expect(actual == expected, "\(location)")
            }
        }

        // Closing stdin must end `run()`, and nothing else may have been written.
        if !steps.contains(where: { if case .closeInput = $0 { true } else { false } }) {
            try stdin.fileHandleForWriting.close()
        }
        try await running.value
        try stdout.fileHandleForWriting.close()
        let extra = await output.remaining()
        #expect(extra.isEmpty, "\(name).jsonl: unexpected extra stdout: \(extra)")
    }

    @Test("Every fixture on disk is replayed")
    func allFixturesCovered() throws {
        let directory = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".jsonl") }
            .map { String($0.dropLast(".jsonl".count)) }
        #expect(Set(onDisk) == Set(Self.fixtures))
    }
}

enum Transcript {
    enum Step {
        case send(String)
        case expect(JSONValue)
        case closeInput
    }

    static func load(_ name: String) throws -> [Step] {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Fixtures"))
        let text = try String(contentsOf: url, encoding: .utf8)
        return try text.split(separator: "\n").enumerated().compactMap { index, line -> Step? in
            let entry = try JSONCoding.decoder.decode(JSONValue.self, from: Data(line.utf8))
            if let message = entry["send"] {
                // Re-encode so the agent sees exactly one compact line.
                let data = try JSONCoding.encoder.encode(message)
                return .send(String(decoding: data, as: UTF8.self))
            } else if let raw = entry["sendRaw"]?.stringValue {
                return .send(raw)
            } else if let expected = entry["expect"] {
                return .expect(expected)
            } else if entry["closeInput"] != nil {
                return .closeInput
            } else if entry["comment"] != nil {
                return nil
            }
            throw FixtureError(message: "\(name).jsonl line \(index + 1): unknown step \(line)")
        }
    }

    /// True if `json` is a well-formed JSON-RPC 2.0 request, notification, or response.
    static func isJSONRPC(_ json: JSONValue) -> Bool {
        if (try? IncomingMessage.classify(json)) != nil {
            return true
        }
        // `classify` rejects error responses with a null ID (it only reads peer
        // messages), but they're valid for errors on unparseable input.
        return json["jsonrpc"] == "2.0" && json["id"] == .null && json["error"] != nil
    }

    struct FixtureError: Error, CustomStringConvertible {
        var message: String
        var description: String { message }
    }
}

/// Collects newline-delimited lines from a file handle, with a timeout per read.
actor LineCollector {
    private var lines: [String] = []
    private var finished = false
    private var waiter: (id: Int, continuation: CheckedContinuation<String?, Never>)?
    private var nextWaiterID = 0

    init(reading handle: FileHandle) {
        Task { await self.pump(handle) }
    }

    func next(timeout: Duration) async -> String? {
        if !lines.isEmpty { return lines.removeFirst() }
        if finished { return nil }
        let id = nextWaiterID
        nextWaiterID += 1
        return await withCheckedContinuation { continuation in
            waiter = (id, continuation)
            Task {
                try? await Task.sleep(for: timeout)
                self.expire(id)
            }
        }
    }

    /// Everything still unread, once the writer has closed.
    func remaining() async -> [String] {
        var rest: [String] = []
        while let line = await next(timeout: .seconds(5)) {
            rest.append(line)
        }
        return rest
    }

    private func pump(_ handle: FileHandle) async {
        do {
            for try await line in LineReader.lines(from: handle) {
                deliver(String(decoding: line, as: UTF8.self))
            }
        } catch {}
        finished = true
        if let waiter {
            self.waiter = nil
            waiter.continuation.resume(returning: nil)
        }
    }

    private func deliver(_ line: String) {
        if let waiter {
            self.waiter = nil
            waiter.continuation.resume(returning: line)
        } else {
            lines.append(line)
        }
    }

    private func expire(_ id: Int) {
        guard let waiter, waiter.id == id else { return }
        self.waiter = nil
        waiter.continuation.resume(returning: nil)
    }
}

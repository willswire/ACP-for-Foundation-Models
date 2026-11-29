import Foundation
import Testing

@testable import ACPWire

@Suite("Coding")
struct CodingTests {
    @Test("A new-file diff encodes oldText as explicit null")
    func newFileDiff() throws {
        let json = try JSONValue(encoding: ToolCallContent.diff(Diff(path: "/p/new.swift", oldText: nil, newText: "x")))
        #expect(json == ["type": "diff", "path": "/p/new.swift", "oldText": .null, "newText": "x"])
    }

    @Test("Terminal tool-call content and requests encode per the v1 schema")
    func terminal() throws {
        #expect(try JSONValue(encoding: ToolCallContent.terminal("term-1")) == ["type": "terminal", "terminalId": "term-1"])
        let create = CreateTerminalRequest(sessionId: "s", command: "/bin/sh", args: ["-c", "git status"], cwd: "/p", outputByteLimit: 100)
        #expect(
            try JSONValue(encoding: create) == [
                "sessionId": "s", "command": "/bin/sh", "args": ["-c", "git status"], "cwd": "/p", "outputByteLimit": 100,
            ])
    }

    @Test("Terminal results decode, with or without an exit status")
    func terminalResults() throws {
        let running: JSONValue = ["output": "partial", "truncated": false]
        #expect(try running.decode(as: TerminalOutput.self) == TerminalOutput(output: "partial"))
        let exited: JSONValue = ["output": "", "truncated": true, "exitStatus": ["exitCode": 1, "signal": .null]]
        #expect(try exited.decode(as: TerminalOutput.self) == TerminalOutput(output: "", truncated: true, exitStatus: TerminalExitStatus(exitCode: 1)))
        let killed: JSONValue = ["exitCode": .null, "signal": "SIGKILL"]
        #expect(try killed.decode(as: TerminalExitStatus.self) == TerminalExitStatus(signal: "SIGKILL"))
        #expect(try (["terminalId": "term-1"] as JSONValue).decode(as: CreateTerminalResponse.self).terminalId == "term-1")
    }

    @Test("ToolCallUpdate sends only the fields that changed")
    func sparseToolCallUpdate() throws {
        let json = try JSONValue(encoding: ToolCallUpdate(toolCallId: "call-9", status: .failed))
        #expect(json == ["toolCallId": "call-9", "status": "failed"])
    }

    @Test("Encoded messages never contain a raw newline")
    func singleLine() throws {
        let update = SessionUpdate.agentMessageChunk(.text("line one\nline two\r\n\u{2028}end"))
        let data = try JSONCoding.encoder.encode(SessionNotification(sessionId: "s", update: update))
        #expect(!data.contains(UInt8(ascii: "\n")))
        #expect(!data.contains(UInt8(ascii: "\r")))
        let roundTrip = try JSONCoding.decoder.decode(JSONValue.self, from: data)
        #expect(roundTrip["update"]?["content"]?["text"] == "line one\nline two\r\n\u{2028}end")
    }

    @Test("Permission outcomes decode both variants")
    func permissionOutcome() throws {
        let selected: JSONValue = ["outcome": ["outcome": "selected", "optionId": "allow_always"]]
        let cancelled: JSONValue = ["outcome": ["outcome": "cancelled"]]
        #expect(try selected.decode(as: RequestPermissionResponse.self).outcome == .selected(optionId: "allow_always"))
        #expect(try cancelled.decode(as: RequestPermissionResponse.self).outcome == .cancelled)
    }

    @Test("Missing client capabilities fall back to defaults")
    func defaultCapabilities() throws {
        let json: JSONValue = ["protocolVersion": 1, "clientCapabilities": ["fs": "garbage"]]
        let request = try json.decode(as: InitializeRequest.self)
        #expect(request.clientCapabilities.fs == FileSystemCapabilities(readTextFile: false, writeTextFile: false))
        #expect(request.clientCapabilities.terminal == false)
    }
}

@Suite("Compaction")
struct CompactionCodingTests {
    @Test(
        "session.compaction is detected, absent or null means unsupported",
        arguments: [
            (#"{"protocolVersion":1,"clientCapabilities":{"session":{"compaction":{}}}}"#, true),
            (#"{"protocolVersion":1,"clientCapabilities":{"session":{"compaction":null}}}"#, false),
            (#"{"protocolVersion":1,"clientCapabilities":{"session":{}}}"#, false),
            (#"{"protocolVersion":1}"#, false),
        ])
    func capability(_ json: String, _ expected: Bool) throws {
        let request = try JSONCoding.decoder.decode(InitializeRequest.self, from: Data(json.utf8))
        #expect(request.clientCapabilities.compaction == expected)
    }

    @Test("compaction_update encodes per the v1 schema")
    func update() throws {
        let started = try JSONValue(encoding: SessionUpdate.compactionUpdate(compactionId: "c1", status: .inProgress))
        #expect(started == ["sessionUpdate": "compaction_update", "compactionId": "c1", "status": "in_progress"])
        let done = try JSONValue(encoding: SessionUpdate.compactionUpdate(compactionId: "c1", status: .completed, summary: [.text("- read big.txt")]))
        #expect(
            done == [
                "sessionUpdate": "compaction_update", "compactionId": "c1", "status": "completed",
                "summary": [["type": "text", "text": "- read big.txt"]],
            ])
    }

    @Test("usage_update encodes per the v1 schema")
    func usage() throws {
        let update = try JSONValue(encoding: SessionUpdate.usageUpdate(used: 1200, size: 4096))
        #expect(update == ["sessionUpdate": "usage_update", "used": 1200, "size": 4096])
    }
}

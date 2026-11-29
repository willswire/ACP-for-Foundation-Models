import ACPWire
import Testing

@testable import FMAgent

@Suite("Session history")
struct SessionHistoryTests {
    static func record(_ updates: [SessionUpdate]) -> [SessionUpdate] {
        var history: [SessionUpdate] = []
        for update in updates {
            SessionHistory.append(update, to: &history)
        }
        return history
    }

    @Test("Streamed text joins into one chunk per message")
    func joinsText() {
        let history = Self.record([
            .userMessageChunk(.text("Rename ")),
            .userMessageChunk(.text("the parser")),
            .agentThoughtChunk(.text("Look ")),
            .agentThoughtChunk(.text("first.")),
            .agentMessageChunk(.text("On ")),
            .agentMessageChunk(.text("it.")),
        ])
        #expect(
            history == [
                .userMessageChunk(.text("Rename the parser")),
                .agentThoughtChunk(.text("Look first.")),
                .agentMessageChunk(.text("On it.")),
            ])
    }

    @Test("Tool calls split the text around them")
    func toolCallsSplit() {
        let call = ToolCall(toolCallId: "call-1", title: "Read main.swift", kind: .read, status: .pending)
        let history = Self.record([
            .agentMessageChunk(.text("Reading.")),
            .toolCall(call),
            .toolCallUpdate(ToolCallUpdate(toolCallId: "call-1", status: .completed)),
            .agentMessageChunk(.text("Done.")),
        ])
        #expect(
            history == [
                .agentMessageChunk(.text("Reading.")),
                .toolCall(call),
                .toolCallUpdate(ToolCallUpdate(toolCallId: "call-1", status: .completed)),
                .agentMessageChunk(.text("Done.")),
            ])
    }

    @Test("Live-only updates aren't kept")
    func dropsLiveOnly() {
        let history = Self.record([
            .agentMessageChunk(.text("A")),
            .compactionUpdate(compactionId: "compaction-1", status: .inProgress),
            .currentModeUpdate(currentModeId: "deep"),
            .configOptionUpdate([]),
            .usageUpdate(used: 1200, size: 4096),
            .agentMessageChunk(.text("B")),
        ])
        #expect(history == [.agentMessageChunk(.text("AB"))])
    }

    @Test("Terminals are kept as their output, since their IDs don't outlive the process")
    func terminalsBecomeText() {
        let update = SessionUpdate.toolCallUpdate(ToolCallUpdate(toolCallId: "run-1", status: .completed, content: [.terminal("term-1")]))
        #expect(
            SessionHistory.replacingTerminals(in: update, with: ["term-1": "On branch main\n"])
                == .toolCallUpdate(ToolCallUpdate(toolCallId: "run-1", status: .completed, content: [.content(.text("```\nOn branch main\n```"))])))
        #expect(
            SessionHistory.replacingTerminals(in: update, with: [:])
                == .toolCallUpdate(ToolCallUpdate(toolCallId: "run-1", status: .completed, content: [])))
    }
}

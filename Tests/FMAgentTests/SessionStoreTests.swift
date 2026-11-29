import ACPWire
import Foundation
import FoundationModels
import Testing

@testable import FMAgent

@Suite("Session store")
struct SessionStoreTests {
    let store = SessionStore(
        directory: FileManager.default.temporaryDirectory
            .appending(path: "fmacp-sessions-\(UUID().uuidString)", directoryHint: .isDirectory))

    static func session(saying text: String = "Rename the parser") -> SavedSession {
        SavedSession(
            cwd: "/Users/you/project",
            mode: "deep",
            instructions: "You are a coding agent.",
            tokenCount: 1234,
            transcript: Transcript(entries: [
                .prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: text))]))
            ]),
            history: [
                ["sessionUpdate": "user_message_chunk", "content": ["type": "text", "text": .string(text)]]
            ]
        )
    }

    @Test("A saved session loads back unchanged")
    func roundTrip() throws {
        let saved = Self.session()
        store.save(saved, id: "C143586F-2E09-41F1-B903-73955CE2BD60")
        let loaded = try #require(store.load("C143586F-2E09-41F1-B903-73955CE2BD60"))
        #expect(loaded.cwd == saved.cwd)
        #expect(loaded.mode == saved.mode)
        #expect(loaded.instructions == saved.instructions)
        #expect(loaded.tokenCount == saved.tokenCount)
        #expect(loaded.transcript == saved.transcript)
        #expect(loaded.history == saved.history)
    }

    @Test("Saving again replaces the earlier copy")
    func overwrite() throws {
        let second = Self.session(saying: "second")
        store.save(Self.session(saying: "first"), id: "s1")
        store.save(second, id: "s1")
        #expect(try #require(store.load("s1")).transcript == second.transcript)
    }

    @Test("Unknown, unreadable, and other-format sessions load as nil")
    func missing() throws {
        #expect(store.load("never-saved") == nil)

        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: try #require(store.file(for: "garbled")))
        #expect(store.load("garbled") == nil)

        var future = Self.session()
        future.format = SavedSession.currentFormat + 1
        store.save(future, id: "future")
        #expect(store.load("future") == nil)
    }

    @Test("IDs that aren't plain names never reach the disk", arguments: ["../escape", "a/b", "", ".hidden", String(repeating: "x", count: 200)])
    func unusualIDs(_ id: String) {
        #expect(store.file(for: SessionID(id)) == nil)
        store.save(Self.session(), id: SessionID(id))
        #expect(store.load(SessionID(id)) == nil)
    }

    @Test("Pruning removes only sessions saved before the cutoff")
    func prune() throws {
        store.save(Self.session(), id: "old")
        store.save(Self.session(), id: "new")
        let old = try #require(store.file(for: "old"))
        try FileManager.default.setAttributes([.modificationDate: Date.now - 40 * 24 * 60 * 60], ofItemAtPath: old.path(percentEncoded: false))

        store.prune(before: .now - SessionStore.retention)
        #expect(store.load("old") == nil)
        #expect(store.load("new") != nil)
    }
}

import ACPWire
import Foundation
import FoundationModels

/// What `session/load` and `session/resume` need to pick a conversation back up in
/// a new process: the model's transcript, what the client showed, and the state
/// `FMAgent` keeps beside them.
struct SavedSession: Codable, Sendable {
    /// Bumped when the format changes; files in another format are ignored.
    static let currentFormat = 2

    var format = Self.currentFormat
    var cwd: String
    var mode: String
    /// An `AgentModel` raw value; `nil` in sessions saved before the model picker (PCC).
    var model: String? = nil
    /// The instructions the session started with, kept for compaction.
    var instructions: String
    var tokenCount: Int
    var transcript: Transcript
    /// The `session/update`s the client showed, replayed by `session/load`. Kept apart
    /// from the transcript, which compaction shortens.
    var history: [JSONValue]
}

/// Saved sessions, one JSON file each, in the app container's Application Support.
/// Saving is best effort: failures are logged and never fail a turn.
struct SessionStore: Sendable {
    let directory: URL

    /// How long a session is kept after its last save.
    static let retention: TimeInterval = 30 * 24 * 60 * 60

    static let `default` = SessionStore(
        directory: URL.applicationSupportDirectory
            .appending(path: "com.willswire.fm-acp/Sessions", directoryHint: .isDirectory))

    func save(_ session: SavedSession, id: SessionID) {
        guard let file = file(for: id) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(session).write(to: file, options: .atomic)
        } catch {
            log.error("couldn't save session \(id): \(error)")
        }
    }

    /// `nil` if the session was never saved, has been pruned, or can't be read.
    func load(_ id: SessionID) -> SavedSession? {
        guard let file = file(for: id), let data = try? Data(contentsOf: file) else { return nil }
        do {
            let session = try JSONDecoder().decode(SavedSession.self, from: data)
            guard session.format == SavedSession.currentFormat else {
                log.notice("ignoring session \(id) saved in format \(session.format)")
                return nil
            }
            return session
        } catch {
            log.error("couldn't read saved session \(id): \(error)")
            return nil
        }
    }

    /// Deletes sessions last saved before `date`.
    func prune(before date: Date) {
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
        var pruned = 0
        for file in files where file.pathExtension == "json" {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < date, (try? FileManager.default.removeItem(at: file)) != nil {
                pruned += 1
            }
        }
        if pruned > 0 {
            log.notice("pruned \(pruned) saved sessions")
        }
    }

    /// Session IDs come from the client on resume, so only plain IDs map to a file.
    func file(for id: SessionID) -> URL? {
        let name = id.description
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !name.isEmpty, name.count <= 128, name.unicodeScalars.allSatisfy(allowed.contains) else {
            log.notice("ignoring unusual session ID \(name)")
            return nil
        }
        return directory.appending(path: "\(name).json")
    }

    private var log: Log { Log(category: "sessions") }
}

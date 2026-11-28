// fm-acp-launcher: what the ACP Registry installs and Zed runs. It holds no
// entitlements and no Foundation Models code. If Foundation Models ACP.app is installed, it
// replaces itself with the app's executable (`--acp`), so Zed's stdio pipes pass
// straight through. If not, it answers ACP itself and points the user at the
// TestFlight beta.

import ACPWire
import AppKit
import Foundation

let log = Log(category: "launcher")

let appBundleID = "com.willswire.fm-acp"
let installURL = URL(string: "https://testflight.apple.com/join/6WTmvPTU")!

/// The installed app's executable, if LaunchServices knows of one.
/// `FM_ACP_SIMULATE_MISSING_APP=1` pretends there's none (build copies of the app
/// stay registered on a dev Mac, so deleting the app isn't enough to test this).
func installedAgent() -> String? {
    guard ProcessInfo.processInfo.environment["FM_ACP_SIMULATE_MISSING_APP"] != "1" else { return nil }
    // LaunchServices may know several copies (Xcode builds, old installs) and picks
    // among them arbitrarily, so prefer one in an Applications folder.
    let applicationsFolders = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
    let copies = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: appBundleID)
    let installed = copies.first { copy in
        applicationsFolders.contains { copy.deletingLastPathComponent().standardizedFileURL == $0.standardizedFileURL }
    }
    guard let app = installed ?? copies.first,
          let executable = Bundle(url: app)?.executablePath,
          FileManager.default.isExecutableFile(atPath: executable)
    else { return nil }
    return executable
}

/// Stands in for the agent when the app isn't installed. Its one auth method is
/// "Get the app": authenticating opens the TestFlight page rather than signing in.
actor MissingAppAgent: ACPAgent {
    static let installMethod = AuthMethod(
        id: "install-app",
        name: "Get the app",
        description: "Opens the ACP for Foundation Models beta in TestFlight. The app runs Apple's Foundation Model on Private Cloud Compute or on this Mac."
    )
    // Zed keeps this process across threads, so it stays the launcher until Zed
    // restarts, even once the app is installed.
    static let installMessage = "Foundation Models ACP isn't installed. Choose Get the app to install it with TestFlight, then quit and reopen Zed."
    static let openedStoreMessage = "Opened ACP for Foundation Models in TestFlight. Once it's installed, quit and reopen Zed."
    static let restartMessage = "Foundation Models ACP is installed. Quit and reopen Zed to start using it."

    func initialize(_ request: InitializeRequest) -> InitializeResponse {
        log.notice("app not installed; answering \(request.clientInfo?.name ?? "unknown client") as the launcher")
        return InitializeResponse(
            protocolVersion: 1,
            // Zed restores open threads with `session/load` or `session/resume`;
            // advertising them routes those threads to the install prompt instead of
            // a launch failure.
            agentCapabilities: AgentCapabilities(loadSession: true, sessionCapabilities: SessionCapabilities(resume: true)),
            authMethods: [Self.installMethod],
            agentInfo: Implementation(name: "fm-acp", title: "Foundation Models", version: Self.version)
        )
    }

    func authenticate(_ request: AuthenticateRequest) async throws {
        guard request.methodId == Self.installMethod.id else {
            throw ACPError.invalidParams("unknown auth method \"\(request.methodId)\"")
        }
        if installedAgent() != nil {
            throw ACPError.authRequired(Self.restartMessage)
        }
        await MainActor.run { _ = NSWorkspace.shared.open(installURL) }
        throw ACPError.authRequired(Self.openedStoreMessage)
    }

    func newSession(_ request: NewSessionRequest) throws -> NewSessionResponse {
        throw ACPError.authRequired(installedAgent() == nil ? Self.installMessage : Self.restartMessage)
    }

    func loadSession(_ request: LoadSessionRequest) throws -> LoadSessionResponse {
        throw ACPError.authRequired(installedAgent() == nil ? Self.installMessage : Self.restartMessage)
    }

    func resumeSession(_ request: ResumeSessionRequest) throws -> ResumeSessionResponse {
        throw ACPError.authRequired(installedAgent() == nil ? Self.installMessage : Self.restartMessage)
    }

    func closeSession(_ request: CloseSessionRequest) {}

    func setMode(_ request: SetSessionModeRequest) throws {
        throw ACPError.authRequired(Self.installMessage)
    }

    func setConfigOption(_ request: SetSessionConfigOptionRequest) throws -> SetSessionConfigOptionResponse {
        throw ACPError.authRequired(Self.installMessage)
    }

    func prompt(_ request: PromptRequest) throws -> PromptResponse {
        throw ACPError.authRequired(Self.installMessage)
    }

    func cancel(_ notification: CancelNotification) {}

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
}

if let agent = installedAgent() {
    log.info("exec \(agent) --acp")
    let arguments = [agent, "--acp"]
    var argv = arguments.map { strdup($0) } + [nil]
    execv(agent, &argv)
    // Only reached if exec failed; fall through and answer as the launcher.
    log.error("execv \(agent) failed: \(String(cString: strerror(errno)))")
}

let connection = ACPConnection(input: .standardInput, output: .standardOutput) { _ in
    MissingAppAgent()
}
do {
    try await connection.run()
} catch {
    log.error("connection failed: \(error)")
    exit(1)
}

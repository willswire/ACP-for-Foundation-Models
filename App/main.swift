// fm-acp entry point. With `--acp` (how Zed and the launcher run it) this is the
// stdio agent: stdout carries only protocol messages, diagnostics go through `Log`.
// Without it (opened from Finder or Xcode) it's the setup window.

import ACPWire
import FMAgent
import Foundation
import SwiftUI

let log = Log(category: "main")

if CommandLine.arguments.contains("--acp") {
    log.info("starting agent (pid \(ProcessInfo.processInfo.processIdentifier))")
    let connection = ACPConnection(input: .standardInput, output: .standardOutput) { client in
        FMAgent(client: client)
    }
    do {
        try await connection.run()
        log.info("stdin closed; exiting")
    } catch {
        log.error("connection failed: \(error)")
        exit(1)
    }
} else {
    SetupApp.main()
}

import ACPWire
import Testing

@testable import FMAgent

@Suite("run_command output")
struct RunCommandTests {
    @Test("Exit code 0 completes; anything else fails but still shows the output")
    func exitCodes() {
        let ok = RunCommandTool.format(TerminalOutput(output: "clean\n"), exit: TerminalExitStatus(exitCode: 0), timedOut: false, terminal: "t")
        #expect(ok.text == "Exit code 0.\nclean")
        #expect(ok.status == .completed)
        #expect(ok.display == [.terminal("t")])

        let bad = RunCommandTool.format(TerminalOutput(output: ""), exit: TerminalExitStatus(exitCode: 128), timedOut: false, terminal: "t")
        #expect(bad.text == "Exit code 128.\n(no output)")
        #expect(bad.status == .failed)
    }

    @Test("A timed-out command says it was stopped")
    func timeout() {
        let result = RunCommandTool.format(TerminalOutput(output: "waiting"), exit: TerminalExitStatus(signal: "SIGKILL"), timedOut: true, terminal: "t")
        #expect(result.text.hasPrefix("The command was still running after 120 seconds and was stopped."))
        #expect(result.status == .failed)
    }

    @Test("Long output keeps the last lines")
    func keepsTail() {
        let output = (1...1000).map { "line \($0)" }.joined(separator: "\n")
        let result = RunCommandTool.format(TerminalOutput(output: output), exit: TerminalExitStatus(exitCode: 0), timedOut: false, terminal: "t")
        let lines = result.text.split(separator: "\n")
        #expect(lines[1].hasPrefix("[truncated: earlier output omitted"))
        #expect(lines.last == "line 1000")
        #expect(lines.count == OutputCap.standard.maxLines + 2)
    }

    @Test("Color codes are stripped")
    func stripsEscapes() {
        #expect(RunCommandTool.stripEscapes("\u{1B}[31mfatal:\u{1B}[0m not a git repository") == "fatal: not a git repository")
    }
}

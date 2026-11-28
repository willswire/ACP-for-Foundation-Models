# 8. Run shell commands in the client's terminal

Date: 2026-11-28

## Status

Accepted

## Context

Users ask the agent to run git, builds, and tests. A sandboxed app can't run those itself. ACP lets an agent ask the client to run a command in a terminal (`terminal/*`).

## Decision

- `run_command` asks Zed to run `/bin/sh -c <command>` in the session's `cwd`, after the user approves the command. The sequence is `terminal/create`, then `wait_for_exit`, `output`, and `release`.
- Offer the tool only when the client advertises `terminal`.
- Stop a command still running after 120 seconds. Cancelling the turn kills it.
- The model gets the exit code and the end of the output, within the output cap, with escape sequences removed. A non-zero exit shows as failed.
- Saved history records the output as text, since terminal IDs don't outlive the process.

## Consequences

- Commands run as the user, outside the sandbox. The app itself never starts a process.
- Zed shows live output in the tool call.

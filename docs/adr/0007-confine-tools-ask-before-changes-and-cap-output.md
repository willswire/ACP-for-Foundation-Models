# 7. Confine tools, ask before changes, and cap output

Date: 2026-11-28

## Status

Accepted

## Context

The model runs its own tool-calling loop, so the agent's guardrails live inside each tool.

## Decision

- **Tools:** `read_file`, `list_directory`, `search`, `edit_file`, `write_file`, and `run_command` (ADR 8).
- **Confinement:** every path must resolve inside the session's `cwd`, including through `..` and symlinks. A path outside it is returned to the model as an error it can read.
- **Edits:** `edit_file` replaces an exact string that must appear exactly once. `write_file` only creates new files. Both show the change as a diff.
- **Permissions:** reads, listing, and search never ask. Edits, new files, and commands always ask, offering Allow, Always Allow, and Reject. "Always Allow" lasts for the session, in memory, per tool. A rejection is returned to the model as a tool result.
- **Output caps:** each tool result is capped and the model is told so. On PCC the cap is ~4K tokens or 400 lines; on-device it is ~1K tokens or 120 lines.
- **Turn limit:** after 25 tool calls in one turn, the turn ends with `max_turn_requests`.
- **Cancellation:** cancelling a turn stops the model and its tools, resolves pending permission requests as cancelled, and responds `cancelled`.

## Consequences

- Tool failures are text the model can react to. Throwing would end the whole response.
- "Always Allow" for `run_command` allows every later command in that session.

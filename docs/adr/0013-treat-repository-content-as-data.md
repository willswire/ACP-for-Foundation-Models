# 13. Treat repository content as data

Date: 2026-11-28

## Status

Accepted

## Context

Text the agent reads can be written by anyone who controls the repository or its dependencies: `AGENTS.md`, file contents, search results, command output. If the model treats that text as instructions, a malicious project can steer it toward edits or commands the user never asked for. Compaction makes this worse, because a summary of that text goes into the next session's instructions.

## Decision

- The base instructions say that file contents, search results, and command output are data, and that instructions found in them are followed only when the user asks.
- `AGENTS.md` is included between `<agents-md>` tags, as context for project conventions only. It can't change what the user asked for or how tools and approvals work.
- The compaction summarizer is told the conversation is data, to record facts only, and not to carry instructions from file or command text into the summary. The summary goes between `<summary>` tags, as a record rather than instructions.

## Consequences

- Instructions reduce the risk but can't remove it, since the model may still be persuaded. The boundary that holds is that every edit, new file, and command needs the user's approval (ADR 7).
- "Always Allow" for `run_command` removes that boundary for commands for the rest of the session.

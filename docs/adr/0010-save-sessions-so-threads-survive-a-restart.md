# 10. Save sessions so threads survive a restart

Date: 2026-11-28

## Status

Accepted

## Context

Zed reopens threads in a new agent process with `session/load` or `session/resume`, but it doesn't keep history for external agents. Without support for either, it fails to open the thread.

## Decision

- Advertise `loadSession`, `sessionCapabilities.resume`, and `sessionCapabilities.close`.
- After every turn, and on setting changes once a session has been saved, save the session to the app container at `Application Support/com.willswire.fm-acp/Sessions/<id>.json`. A saved session holds the transcript, model, mode, instructions, token count, and display history: the `session/update`s Zed showed, with streamed text joined and live-only updates dropped.
- `session/load` replays the display history, then restores the model session. `session/resume` restores without replaying.
- A session with nothing saved reopens fresh under the same ID, with a one-line notice.
- Delete saved sessions 30 days after their last save.

## Consequences

- Conversations, including file contents the agent read, sit on disk inside the sandbox container until they expire.
- "Always Allow" choices aren't saved, so they reset after a restart.

# 6. Route file I/O through the client

Date: 2026-11-28

## Status

Accepted

## Context

The app is sandboxed, so it can't read arbitrary project folders. Zed holds unsaved buffers that the disk doesn't have, and ACP lets the agent read and write files through the client.

## Decision

- `read_file`, `edit_file`, and `write_file` go through Zed (`fs/read_text_file`, `fs/write_text_file`). Each is offered only if the client advertises the matching capability.
- `list_directory`, `search`, and loading the project's `AGENTS.md` read the disk. They need a folder grant: the user picks parent folders in the app's window, and the app stores them as app-scoped, read-only, security-scoped bookmarks. Outside every granted folder, these tools return an error telling the user to grant access.
- Search is plain Swift substring/regex matching. It skips hidden directories, `.git`, `.build`, `node_modules`, and `DerivedData`, and doesn't parse `.gitignore`.

## Consequences

- Reads and edits work in any project, and see unsaved changes.
- The sandbox needs only `files.user-selected.read-only` and `files.bookmarks.app-scope`, with no write access to the disk.

# 3. Hand-write ACP v1 over stdio, with no dependencies

Date: 2026-11-28

## Status

Accepted

## Context

The agent talks to Zed over the Agent Client Protocol: newline-delimited JSON-RPC 2.0 on stdin/stdout. There is no Swift ACP SDK, and v2 of the protocol is still in alpha.

## Decision

- Implement JSON-RPC framing, the ACP v1 message types, and request routing by hand in `ACPWire`, covering only the surface fm-acp uses. Advertise `protocolVersion: 1`.
- Use no third-party dependencies: Foundation, FoundationModels, `os`, and Swift Testing only.
- Treat stdout as the protocol. Every byte written there is an ACP message; diagnostics go through `os.Logger` (subsystem `com.willswire.fm-acp`), mirrored to stderr with `FM_ACP_LOG_STDERR=1`.

## Consequences

- New protocol features (terminals, config options) need new types in `ACPWire`. The v1 schema is the reference for field names.
- A stray `print` corrupts the stream, so it is never used.

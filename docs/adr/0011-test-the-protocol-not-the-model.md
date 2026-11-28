# 11. Test the protocol, not the model

Date: 2026-11-28

## Status

Accepted

## Context

Model output isn't deterministic, and Private Cloud Compute isn't available to command-line test runs.

## Decision

- `ACPWireTests` replay recorded `.jsonl` transcripts (`Tests/ACPWireTests/Fixtures`) over real pipes against a scripted agent, and compare every message.
- `FMAgentTests` cover deterministic plumbing only: path confinement, output caps, edit matching, session storage, and history recording.
- Agent behaviour is tested by hand in Zed, with `dev: open acp logs`.

## Consequences

- `swift test` runs without the model.
- Changes to prompts or the model's behaviour need a manual check in Zed.

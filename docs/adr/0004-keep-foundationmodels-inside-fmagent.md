# 4. Keep FoundationModels inside FMAgent

Date: 2026-11-28

## Status

Accepted

## Context

The protocol layer should build and test anywhere `swift test` runs, and callers shouldn't have to care how the model works.

## Decision

- `ACPWire` is pure Foundation. It defines `ACPAgent` (what the agent implements) and `ACPClient` (what the agent may call back into), and `ACPConnection` connects them to stdio.
- `FMAgent` is the only module that imports `FoundationModels`. It conforms to `ACPAgent` and keeps all session state in an actor.
- Interfaces stay small: callers of `FMAgent` never see token budgets, compaction, quota, or model availability.
- The app and the launcher are thin entry points over these modules. The launcher depends on `ACPWire` only.

## Consequences

- `ACPWire` is tested against recorded transcripts with a scripted agent (ADR 11), without a model.
- Model-specific behaviour (reasoning levels, quotas, context sizes) changes only `FMAgent`.

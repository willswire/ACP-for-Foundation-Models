# 9. Compact the conversation near the context limit

Date: 2026-11-28

## Status

Accepted

## Context

Both models have small context windows (~32K and 8K tokens), and tool results fill them fast.

## Decision

- Before each request, compare the transcript's token count with the model's `contextSize`. At 75%, summarize the transcript with the same model in a separate, tool-less session. Then continue in a fresh `LanguageModelSession` whose instructions carry the summary.
- Also compact after a `contextSizeExceeded` error, so the next prompt works.
- Show compaction with `compaction_update` when the client advertises `session.compaction`. Otherwise show a one-line "Compacted conversation" message.
- `FM_ACP_CONTEXT_SIZE=<tokens>` overrides the context size, for testing.

## Consequences

- Long threads keep working, but the model forgets details the summary dropped.
- The visible thread is unaffected: saved display history is kept apart from the transcript (ADR 10).

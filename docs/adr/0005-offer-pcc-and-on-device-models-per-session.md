# 5. Offer PCC and on-device models per session

Date: 2026-11-28

## Status

Accepted

## Context

Apple offers two Foundation Models:

- `PrivateCloudComputeLanguageModel`: ~32K context, reasoning, a usage quota.
- `SystemLanguageModel.default`, on-device: 8K context, no reasoning, no quota.

Both support tool calling. ACP's session config options let an agent offer pickers that Zed shows in the agent panel.

## Decision

- Each session runs on `pcc` or `system`, named as Apple's `fm` CLI names them. New sessions start on PCC when it's ready, otherwise on-device.
- Offer a **Model** config option (category `model`). Offer a **Reasoning** option (Light/Deep, category `mode`) only while the model can reason. Also send Light/Deep as legacy session `modes`, for clients without config options. On-device turns send no reasoning level.
- Switching models keeps the transcript, dropping reasoning entries for a model that can't read them. If the thread no longer fits, the next turn compacts first (ADR 9).
- Check the PCC quota before each PCC turn; when it's used up, explain and end the turn.
- Use one auth method, `apple-account`. `session/new` returns `auth_required` only when neither model is available.
- Stream reasoning as `agent_thought_chunk` when the framework exposes reasoning text.

## Consequences

- Tool output caps follow the model (ADR 7), since 8K context fills quickly.
- Saved sessions record their model. Sessions saved before the picker existed reopen on PCC.

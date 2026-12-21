# Local LLM features through Ollama: layout by sentence

Closes [tomlin256/Rectangle#7](https://github.com/tomlin256/Rectangle/issues/7).

Status: drafted 2026-12-21; awaiting approval.

Independent of Auto-Rectangle (`docs/plans/auto-rectangle.md`, tomlin256/Rectangle#6): neither plan waits on the
other.

## Goal

- Layout by sentence: "terminal left third, browser the rest, Slack on the other display" places the windows.
- The model runs locally in Ollama; nothing leaves the Mac. Without Ollama running, the feature is absent
  and says why, naming the address it tried and the setting that changes it.

## Design

- An `LLMClient` protocol with one implementation, `OllamaClient` (`/api/chat`, JSON-schema output, a timeout).
  Address and model name are settings with no default model: unset is a loud error naming the setting.
- The prompt carries the running apps (names only) and the active mode's positions; the reply is a list of
  (app, position id). Every entry is checked against both lists before anything moves; an unknown one is
  shown, not guessed.
- Positions come from the active snap mode. If Auto-Rectangle's `SnapModePositions` has landed it is used;
  otherwise this plan adds it (same protocol, same tests).
- Entry point: a menu item and shortcut opening a one-line panel, with a preview of the placements before
  Return applies them.

## Steps (each: gate green, checkpoint commit, push)

0. Done 2026-12-21: the issue, this plan, linked both ways, In progress.
1. Probe, read-only: which local models return valid schema output for ten sample sentences, and how fast.
   The result picks the recommended model and is written into the plan.
2. `LLMClient` and `OllamaClient`. Tests: a local stub HTTP server gives a good reply, a malformed one, a
   refusal, a timeout and no server; each maps to a named error.
3. Request building and reply validation, pure Swift. Tests: unknown app, unknown position, duplicate app,
   empty reply.
4. The panel, preview and apply. Tests: the view model with a fake `LLMClient`; apply calls the same
   placement path a snap does.
5. Install, try by hand, Outcome.

## Self-review

- Small local models may fail the schema too often; step 1 decides whether the plan goes on at all.
- Latency of seconds is fine for a typed command, which is why this is the LLM feature chosen first.
- App names in the prompt stay local, but the address setting could point elsewhere: the settings text says so.

## Later candidates (an issue each, only if wanted)

- A zone layout from a description ("three columns, the middle one wide") opened in the zone editor.
- Cold start for Auto-Rectangle from similar apps; `LSApplicationCategoryType` may do it with no model.
- Ask the settings editor a question, answered from the raw settings catalog.

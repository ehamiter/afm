# AFM Improvement TODO

Organized by category. Items marked `[quick]` are low-effort; `[involved]` require more design work.

---

## UI / UX

### Input

- **Multi-line input support.** Common need: pasting code blocks or long text. Options:
  - Detect a trailing `\` on the line and continue reading.
  - Enter block-mode with a `/block` command that reads until a terminator line (e.g. `---` or `.`).
  [involved]

- **Tab-completion for `/` meta-commands.** Register a readline completion callback (`rl_completion_entry_function`) so pressing Tab after `/` cycles through `/exit`, `/reset`, `/save`, etc. [involved]

---

## Functionality

### Config / Session Options Are Not Wired Up

- **`temperature`, `maxResponseTokens`, and `guardrails` are parsed from config but never passed to `LanguageModelSession`.** `AFMSession.makeSession()` only uses `config.systemPrompt`. Check the FoundationModels API for `LanguageModelSession.GenerationOptions` or equivalent and thread these through. [involved]

- **`config.tools` array is parsed but tools are never registered.** `Tools.swift` defines `ShellTool` and `ClipboardTool` but they are never instantiated or passed to the session. Wire them up: read `config.tools`, build the tool list, and pass it to `LanguageModelSession(instructions:tools:)` (or the equivalent API). [involved]

---

## Code Quality & Efficiency

### Duplication

- **`send()` and `retryLast()` in `Session.swift` are ~50 lines of near-identical code.** Extract a private `streamResponse(to:) async throws -> String` helper that handles the streaming loop, RTL detection, spinner management, and output. Both methods call it; `retryLast()` becomes ~5 lines. [involved]

### Performance

- **`HistoryStore.listSessions()` decodes every JSON file on each call.** For `/sessions` and `--list-sessions` only the `id`, `created_at`, and first message are needed. Consider a lightweight index file (`index.json`) updated on each save, or a `SessionSummary` struct that stores only the metadata needed for listing. [involved]

- **`ContextManager.applySlidingStrategy()` removes only one turn per overflow.** If a single message is very large, this may require many back-and-forth overflow/retry cycles. Consider removing in larger increments (e.g. oldest 25%) or at minimum looping until the window is likely clear. [involved]

### Signal / Save Race Condition

- **Session save in the SIGINT handler uses an un-awaited `Task {}`.** In `main.swift:222–235`, the signal handler spawns a Task and immediately calls `exit(0)` — the Task may never run. The session save is therefore unreliable on Ctrl-C. Fix: use a `DispatchSemaphore` or restructure so the signal cancels generation and lets the REPL's normal exit path handle saving. [involved]

---

## Markdown / Output Rendering

- **Only `**bold**` is rendered; `*italic*`, `` `code` ``, and fenced code blocks are ignored.** The model frequently uses these. Extend `processMarkdown()` to handle at minimum:
  - `*italic*` → `\u{1b}[3m` / `\u{1b}[23m`
  - `` `code` `` → `\u{1b}[7m` (reverse video) or a distinct color
  - Numbered and bulleted lists: indent and add symbols for visual hierarchy
  [involved]

- **Code blocks in streaming mode will be partially styled.** If a response contains a fenced code block, the backticks and language tag will appear in the output. At minimum, suppress the triple-backtick markers in TTY mode. [involved]

---

## Testing

- **No tests for `REPL`, `Session`, `HistoryStore`, or `Output` logic.** Only `ConfigTests` and `ContextManagerTests` exist. Priority additions:
  - `HistoryStore`: save/load round-trip, `mostRecent()`, missing file handling, path traversal rejection (after fix above).
  - `OutputManager`: `processMarkdown()` edge cases (chunk boundaries splitting `**`, unterminated bold at end of response).
  - `RTL`: unit-test `visualReorderLine()` with known Hebrew/Arabic + Latin mixed strings.
  [involved]

- **`ContextManagerTests` doesn't test `summarize` strategy** (requires a live model call). Consider a protocol abstraction for the summarization call so a mock can be injected in tests. [involved]

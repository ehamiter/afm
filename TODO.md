# AFM Improvement TODO

Organized by category. Items marked `[quick]` are low-effort; `[involved]` require more design work.

---

## UI / UX

### Prompts & Feedback

- **Style status/info messages distinctly from errors.** Currently `/reset`, session-saved, and overflow messages all use plain `print()`. Add a `Term.info` (e.g. dim/italic) and `Term.warning` color so the user can immediately tell what is a model response vs. a system notice. [quick]

- **Notify the user when context is silently trimmed.** When the sliding/truncate strategy fires, the user has no idea it happened. Print something brief like `[context trimmed — oldest turns removed]` to stderr before the retry. [quick]

- **Error messages in REPL loop should go to stderr.** Lines like `print("\nContext window full...")` in `REPL.swift:64` go to stdout, polluting piped output. Switch to `fputs(..., stderr)`. [quick]

- **Suppress greeting in non-TTY stdout.** `printGreeting()` always fires in interactive mode regardless of `stdoutIsaTTY`. If stdout is piped (e.g. `afm | tee log.txt`), the greeting ends up in the output stream. [quick]

- **Add `/clear` meta-command** to erase the screen (`\u{1b}[2J\u{1b}[H`) without resetting the session context. Common UX expectation for REPL tools. [quick]

### Session List Display

- **Show turn count in `/sessions` and `--list-sessions`.** The table currently shows ID, date, and first message. Adding a turn-count column (e.g. `12t`) gives a quick sense of session length without loading the full file. [quick]

- **Fix duplicate list-sessions code.** The same table-printing logic appears verbatim in both `main.swift:158–163` and `REPL.swift:155–161`. Extract a shared `printSessionTable(_ records:)` free function. [quick]

- **Add `/delete <id>` meta-command** to remove a saved session from disk. Right now there is no in-tool way to clean up old sessions. [quick]

- **Column widths adapt to content.** The table uses hard-coded `%-30s %-25s` widths. Wide session IDs (ISO timestamps are 19 chars + padding) are fine now but custom-named sessions can overflow. Consider computing column widths from actual content. [involved]

### Input

- **Multi-line input support.** Common need: pasting code blocks or long text. Options:
  - Detect a trailing `\` on the line and continue reading.
  - Enter block-mode with a `/block` command that reads until a terminator line (e.g. `---` or `.`).
  [involved]

- **Tab-completion for `/` meta-commands.** Register a readline completion callback (`rl_completion_entry_function`) so pressing Tab after `/` cycles through `/exit`, `/reset`, `/save`, etc. [involved]

- **Readline history deduplication.** Currently every input line is added to history unconditionally. Skip adding if the line is identical to the previous entry (`history_get(history_length)` check). [quick]

---

## Functionality

### Config / Session Options Are Not Wired Up

- **`temperature`, `maxResponseTokens`, and `guardrails` are parsed from config but never passed to `LanguageModelSession`.** `AFMSession.makeSession()` only uses `config.systemPrompt`. Check the FoundationModels API for `LanguageModelSession.GenerationOptions` or equivalent and thread these through. [involved]

- **`config.tools` array is parsed but tools are never registered.** `Tools.swift` defines `ShellTool` and `ClipboardTool` but they are never instantiated or passed to the session. Wire them up: read `config.tools`, build the tool list, and pass it to `LanguageModelSession(instructions:tools:)` (or the equivalent API). [involved]

### Resumed Sessions

- **`/resume` inside the REPL does not update `sessionID`.** When a user does `/resume <id>`, subsequent auto-save (or `/save`) writes to `self.sessionID` (the new session's timestamp ID), not the resumed session's ID. This creates a duplicate session file. Fix: update `sessionID` after a successful resume, or save always under the original resumed ID. [quick]

- **`--resume` flag in one-shot mode is silently ignored.** Piped stdin or `-p` mode checks `args.resume` only to populate `initialTurns`, but `initialTurns` is never forwarded to `runOneShot`. This means `afm --resume <id> -p "continue from here"` discards the prior context. [quick]

### New Commands / Flags

- **Add `/stats` meta-command** showing current turn count, estimated session age, and which overflow strategy is active. Cheap to implement, useful for power users. [quick]

- **Add `/undo` (or `/pop`)** to remove the last user+assistant exchange from context. Useful when a response goes off the rails and the user wants to rephrase. [quick]

- **Add `--no-save` flag** to run a session without persisting it (privacy / scratch use case), complementing the existing `saveSessions` config key. [quick]

---

## Code Quality & Efficiency

### Duplication

- **`send()` and `retryLast()` in `Session.swift` are ~50 lines of near-identical code.** Extract a private `streamResponse(to:) async throws -> String` helper that handles the streaming loop, RTL detection, spinner management, and output. Both methods call it; `retryLast()` becomes ~5 lines. [involved]

### Type Safety

- **`config.contextWindowStrategy` should be a Swift enum, not a raw `String`.** A typo in a JSON config silently falls through to the `default:` case (sliding). Define `enum ContextWindowStrategy: String, Codable` with cases `sliding`, `truncate`, `summarize`, `error`. [quick]

- **`Turn.role` should be an enum.** Defined as `var role: String`, a typo (`"assisant"`) is undetectable. Define `enum TurnRole: String, Codable { case user, assistant }` and use it throughout. Adjust `ContextManager.append(role:)` signature accordingly. [quick]

### Path Handling

- **Session file paths are built by string concatenation.** `sessionsDir + record.id + ".json"` is fragile if `sessionsDir` lacks a trailing `/`. Use `URL(fileURLWithPath: sessionsDir).appendingPathComponent(record.id + ".json").path` instead. Affects `HistoryStore.save()`, `load()`. [quick]

- **`/save <name>` does not sanitize the name.** A user (or script) can pass `../../etc/crontab` as a session name and the save will write outside the sessions directory. Sanitize: reject names containing `/` or `..`, or use `URL.appendingPathComponent` which does not traverse. [quick]

### Performance

- **`HistoryStore.listSessions()` decodes every JSON file on each call.** For `/sessions` and `--list-sessions` only the `id`, `created_at`, and first message are needed. Consider a lightweight index file (`index.json`) updated on each save, or a `SessionSummary` struct that stores only the metadata needed for listing. [involved]

- **`makeSessionID()` and `makeCreatedAt()` each create a new `ISO8601DateFormatter`** and call `Date()` separately, causing a tiny timestamp skew between session ID and `createdAt`. Create both from the same `Date()` instance and share a single cached formatter. [quick]

- **`ContextManager.applySlidingStrategy()` removes only one turn per overflow.** If a single message is very large, this may require many back-and-forth overflow/retry cycles. Consider removing in larger increments (e.g. oldest 25%) or at minimum looping until the window is likely clear. [involved]

### Summarize Strategy

- **The synthetic "What have we discussed so far?" prompt in `applySummarizeStrategy()` is model-dependent.** If the model interprets it differently, the summary framing may be misunderstood by the main session. A more robust approach: store the summary as a prefixed system-style note, e.g. `[PRIOR CONTEXT SUMMARY]: …`, inserted as the first user turn with a neutral assistant acknowledgement. [involved]

### Signal / Save Race Condition

- **Session save in the SIGINT handler uses an un-awaited `Task {}`.** In `main.swift:222–235`, the signal handler spawns a Task and immediately calls `exit(0)` — the Task may never run. The session save is therefore unreliable on Ctrl-C. Fix: use a `DispatchSemaphore` or restructure so the signal cancels generation and lets the REPL's normal exit path handle saving. [involved]

---

## Markdown / Output Rendering

- **Only `**bold**` is rendered; `*italic*`, `` `code` ``, and fenced code blocks are ignored.** The model frequently uses these. Extend `processMarkdown()` to handle at minimum:
  - `*italic*` → `\u{1b}[3m` / `\u{1b}[23m`
  - `` `code` `` → `\u{1b}[7m` (reverse video) or a distinct color
  - Numbered and bulleted lists: indent and add symbols for visual hierarchy
  [involved]

- **`endResponse()` always appends a blank line, but `printFull()` in non-streaming mode also calls `print()`.** If the model's response already ends with a newline, the output gets double-spaced. Normalize: strip a trailing newline from `fullResponse` before calling `printFull`. [quick]

- **Code blocks in streaming mode will be partially styled.** If a response contains a fenced code block, the backticks and language tag will appear in the output. At minimum, suppress the triple-backtick markers in TTY mode. [involved]

---

## Testing

- **No tests for `REPL`, `Session`, `HistoryStore`, or `Output` logic.** Only `ConfigTests` and `ContextManagerTests` exist. Priority additions:
  - `HistoryStore`: save/load round-trip, `mostRecent()`, missing file handling, path traversal rejection (after fix above).
  - `OutputManager`: `processMarkdown()` edge cases (chunk boundaries splitting `**`, unterminated bold at end of response).
  - `RTL`: unit-test `visualReorderLine()` with known Hebrew/Arabic + Latin mixed strings.
  [involved]

- **`ContextManagerTests` doesn't test `summarize` strategy** (requires a live model call). Consider a protocol abstraction for the summarization call so a mock can be injected in tests. [involved]

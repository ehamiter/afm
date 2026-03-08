# `afm` — Apple Foundation Model CLI: Implementation Plan

A Swift CLI for interactive chat with on-device Apple Intelligence via the `FoundationModels` framework.

---

## Goals

- Interactive REPL-style chat session with the on-device language model
- Persistent config file for persona, model tuning, and UX preferences
- One-shot mode for Unix pipeline composability
- Session history persistence and resumption
- Tool use (shell execution, clipboard access) behind confirmation prompts
- Graceful handling of model unavailability, context overflow, and signals

---

## Platform Requirements

- macOS 26 (Tahoe) or later
- Apple Silicon Mac
- Apple Intelligence enabled and model downloaded
- Swift 6.0+
- No third-party dependencies — Apple frameworks only

---

## Project Structure

```
afm/
├── Package.swift
├── README.md
├── Sources/
│   └── afm/
│       ├── main.swift              # Entry point, argument parsing
│       ├── Config.swift            # Config loading and schema
│       ├── Session.swift           # LanguageModelSession wrapper
│       ├── REPL.swift              # Interactive readline loop
│       ├── Tools.swift             # Tool definitions (shell, clipboard)
│       ├── ContextManager.swift    # Context window strategy
│       ├── HistoryStore.swift      # Session save/load/resume
│       ├── Output.swift            # Streaming output, spinner
│       └── Signals.swift           # SIGINT / SIGTERM handling
└── Tests/
    └── afmTests/
        ├── ConfigTests.swift
        └── ContextManagerTests.swift
```

---

## Package.swift

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "afm",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "afm",
            path: "Sources/afm"
        ),
        .testTarget(
            name: "afmTests",
            dependencies: ["afm"]
        )
    ]
)
```

---

## Config

### File Location

```
~/.config/afm/config.json
```

### Full Schema

```json
{
  "system_prompt": "You are a helpful assistant.",
  "call_me_by_name": "Eric",
  "greeting": "Hi, {name}! What's up?",

  "model": "default",
  "temperature": 0.7,
  "max_response_tokens": 1024,
  "guardrails": true,

  "stream_output": true,
  "prompt_symbol": "❯",
  "thinking_indicator": true,

  "context_window_strategy": "sliding",
  "context_window_max_turns": 20,

  "history_file": "~/.local/share/afm/readline_history",
  "save_sessions": true,
  "sessions_dir": "~/.local/share/afm/sessions/",

  "tools": []
}
```

### Field Descriptions

| Field | Type | Default | Description |
|---|---|---|---|
| `system_prompt` | string | `"You are a helpful assistant."` | Instructions prepended to every session |
| `call_me_by_name` | string | null | If set, used in greeting and available to the model as context |
| `greeting` | string | `"Hi, {name}! What's up?"` | Opening message. Use `{name}` placeholder. Set to `""` to suppress |
| `model` | string | `"default"` | Which `SystemLanguageModel` variant to use. Currently only `"default"` is valid; future-proofed for additional sizes |
| `temperature` | float | 0.7 | Passed to `GenerationOptions`. Lower = more deterministic. Range: 0.0–1.0 |
| `max_response_tokens` | int | 1024 | Token budget per response |
| `guardrails` | bool | true | Whether to apply Apple's built-in content filtering |
| `stream_output` | bool | true | Print tokens as they arrive vs. waiting for full response |
| `prompt_symbol` | string | `"❯"` | The input prompt glyph |
| `thinking_indicator` | bool | true | Show a spinner while waiting for first token |
| `context_window_strategy` | string | `"sliding"` | How to handle context overflow. See Context Management below |
| `context_window_max_turns` | int | 20 | Max turns to retain in `sliding` mode |
| `history_file` | string | `~/.local/share/afm/readline_history` | Path for readline history persistence |
| `save_sessions` | bool | true | Auto-save full transcripts on exit |
| `sessions_dir` | string | `~/.local/share/afm/sessions/` | Directory for saved session JSON files |
| `tools` | array | `[]` | List of enabled tools. Valid values: `"shell"`, `"clipboard"` |

### Config.swift

- Decode `config.json` with `JSONDecoder` into a `Config` struct with default values for all fields
- Expand `~` in path fields using `FileManager`
- If no config file exists, proceed with all defaults — do not error
- Validate `temperature` is in `0.0...1.0` and warn to stderr if not

---

## Entry Point

### CLI Arguments

Parse with a simple manual arg parser (no SPM ArgumentParser dependency needed given the small surface area, but ArgumentParser is acceptable if desired).

```
USAGE:
  afm                          Start interactive session
  afm -p <prompt>              One-shot mode, reads stdin if no prompt given
  afm --resume                 Resume most recent saved session
  afm --resume <session-id>    Resume a specific session
  afm --list-sessions          List saved sessions
  afm --config <path>          Use an alternate config file
  afm --version                Print version and exit
  afm --help                   Print usage and exit
```

### main.swift Flow

```
1. Parse args
2. Load config (default path or --config override)
3. Check SystemLanguageModel.default.isAvailable
   → If not: print actionable error and exit(1)
4. Detect TTY: isatty(STDIN_FILENO)
   → TTY: launch REPL
   → Not TTY (pipe): run one-shot mode
5. If -p / --prompt flag: run one-shot mode with given string
```

---

## Session Wrapper

### Session.swift

Wraps `LanguageModelSession` with retry logic and error mapping.

```swift
actor AFMSession {
    private var session: LanguageModelSession
    private let config: Config

    init(config: Config) throws
    func send(_ input: String) async throws -> AsyncStream<String>
    func reset()
}
```

- On init, construct `LanguageModelSession` with `instructions:` set to the resolved system prompt
- `send()` calls `session.streamResponse(to:)` and surfaces the `AsyncStream<String>` to the caller
- Wrap calls in a `do/catch` and map `LanguageModelSession.Error` cases:
  - `.modelUnavailable` → print message, offer to retry or quit
  - `.contextWindowExceeded` → hand off to `ContextManager`, then retry
  - `.generationCancelled` → silent (user hit Ctrl-C)
  - all others → print to stderr

---

## REPL

### REPL.swift

The interactive loop. Depends on `linenoiseSwift` or the system `readline` via a thin C shim for history and line editing. Alternatively, use a simple `readLine(strippingNewline:)` loop if you want zero dependencies — this loses arrow-key history navigation but is simpler.

**Recommendation:** Use `readline` via a small `readline.h` bridging header to get history and Ctrl-R search without adding a Swift package dependency.

```
Loop:
  1. Print prompt symbol
  2. Read line (with readline history)
  3. Handle meta-commands (see below)
  4. Append to history file
  5. Start spinner if config.thinkingIndicator
  6. Call session.send(input)
  7. Stream tokens to stdout
  8. On completion: newline, continue loop
```

### Meta-Commands

These are handled client-side, never sent to the model:

| Command | Action |
|---|---|
| `/exit` or `/quit` | Save session if enabled, exit cleanly |
| `/reset` | Clear context, start a fresh session |
| `/save [name]` | Save current session with optional name |
| `/sessions` | List saved sessions |
| `/resume <id>` | Load a previous session into current context |
| `/config` | Print resolved config to stdout |
| `/help` | Print meta-command list |

---

## Streaming Output

### Output.swift

- If `stream_output: true`: write each token chunk to stdout as it arrives using `print(chunk, terminator: "")`; flush with `fflush(stdout)` after each chunk
- If `stream_output: false`: buffer the full response then print
- Spinner: a simple async `Task` that cycles through `⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏` on a 100ms timer, cancelled and cleared when the first token arrives
- The spinner must write to stderr, not stdout, so it doesn't pollute piped output

---

## Signal Handling

### Signals.swift

- Trap `SIGINT` (Ctrl-C)
  - If a generation is in flight: cancel the current `Task`, print a newline, return to prompt. Do **not** exit.
  - If at the prompt with no input: save session if enabled, then exit(0)
- Trap `SIGTERM`: save session, exit(0)
- Use `signal()` or `DispatchSource.makeSignalSource()`. The latter is preferred in async Swift.

```swift
let sigintSource = DispatchSource.makeSignalSource(signal: SIGINT)
sigintSource.setEventHandler {
    if currentGenerationTask != nil {
        currentGenerationTask?.cancel()
        currentGenerationTask = nil
    } else {
        saveAndExit()
    }
}
sigintSource.resume()
```

---

## Context Management

### ContextManager.swift

`LanguageModelSession` throws when the context window is exceeded. `ContextManager` intercepts this and applies the configured strategy before retrying.

### Strategies

**`sliding`** (default)
Drop the oldest N turns (not the system prompt) until the request fits. `context_window_max_turns` sets the hard cap regardless of overflow. Simple and predictable.

**`summarize`**
When overflow is detected, send a secondary request to the model asking it to summarize the oldest half of the conversation into a single condensed turn, then replace those turns with the summary. Preserves more semantic content at the cost of an extra model call.

**`truncate`**
Drop turns from the oldest end until it fits. Simpler than sliding — no max-turns cap, just cut until it works.

**`error`**
Don't recover — surface the error to the user with a message explaining the context window is full, and offer `/reset`.

### Implementation Note

`LanguageModelSession` in the current API does not expose a token counter. The context manager must catch the overflow error reactively and trim, then reconstruct a new session with the trimmed history. Keep an internal `[(role: String, content: String)]` array as the source of truth for conversation history; the session object is disposable.

---

## Session History

### HistoryStore.swift

Sessions are stored as JSON files:

```json
{
  "id": "2025-07-04T14-32-01",
  "created_at": "2025-07-04T14:32:01Z",
  "system_prompt": "You are a helpful assistant.",
  "turns": [
    { "role": "user", "content": "What is Brobdingnagian?" },
    { "role": "assistant", "content": "It means gigantic, from Gulliver's Travels..." }
  ]
}
```

- On exit (clean or SIGTERM), if `save_sessions: true`, write the session file to `sessions_dir`
- File name: `<ISO8601-timestamp>.json`
- `--list-sessions` reads the directory, sorts by date, and prints a table: `ID | Date | First user turn (truncated to 60 chars)`
- `--resume` reconstructs history into a new `LanguageModelSession` by replaying turns. The model does not re-generate — turns are injected as prior context.

---

## Tool Use

### Tools.swift

Enabled via `"tools": ["shell", "clipboard"]` in config.

Define each tool using the `@Tool` macro from `FoundationModels`:

#### `shell` tool

```swift
@Tool
struct ShellTool {
    let name = "run_shell"
    let description = "Run a shell command and return its stdout. Always ask the user before running."

    func call(command: String) async throws -> String
}
```

Before executing, print the proposed command to the user and require explicit `y` confirmation. Never run without confirmation. Output is returned to the model as the tool result.

#### `clipboard` tool

```swift
@Tool
struct ClipboardTool {
    let name = "read_clipboard"
    let description = "Read the current contents of the system clipboard."

    func call() async throws -> String
}
```

Uses `NSPasteboard.general.string(forType: .string)`.

### Security Notes

- `shell` tool is disabled by default and must be explicitly enabled in config
- Commands are passed to `/bin/sh -c` — no sandboxing. Document this clearly.
- Consider a `tools_require_confirmation: true` config field to allow power users to disable the confirmation prompt

---

## One-Shot Mode

When invoked with `-p` or when stdin is not a TTY:

```
afm -p "summarize this" < file.txt
afm --prompt "What is the capital of France?"
echo "translate this to Spanish: hello world" | afm
```

- No greeting, no spinner (unless stderr is a TTY)
- Read prompt from flag value or from stdin
- Send to model, stream response to stdout
- Exit 0 on success, 1 on error
- Respects `system_prompt` from config

---

## Error Handling Summary

| Condition | Behavior |
|---|---|
| Model not available on launch | Print clear message with troubleshooting steps, exit(1) |
| Model becomes unavailable mid-session | Print warning, offer retry with `[r]etry / [q]uit` prompt |
| Context window exceeded | Apply `context_window_strategy`, retry transparently |
| Generation cancelled (Ctrl-C) | Return to prompt cleanly |
| Config file malformed JSON | Print parse error with line number, fall back to defaults |
| Config field out of range | Warn to stderr, clamp to valid range, continue |
| Session file write fails | Warn to stderr, continue (don't crash on save failure) |

---

## Implementation Order

Build in this sequence so each phase is independently testable:

1. **Phase 1 — Scaffold**: `Package.swift`, `main.swift` arg parsing, `Config.swift` loading, availability check
2. **Phase 2 — Bare session**: `Session.swift` + `REPL.swift` with simple `readLine()`, no history, no streaming, no signals
3. **Phase 3 — Output polish**: Streaming tokens, spinner, readline history via C shim
4. **Phase 4 — Signal handling**: `Signals.swift`, clean Ctrl-C behavior
5. **Phase 5 — Context management**: `ContextManager.swift` with all three strategies
6. **Phase 6 — Session persistence**: `HistoryStore.swift`, `--resume`, `--list-sessions`
7. **Phase 7 — One-shot mode**: TTY detection, `-p` flag, pipe input
8. **Phase 8 — Tools**: `shell` and `clipboard` tools behind confirmation prompts
9. **Phase 9 — Polish**: `--version`, `/config` meta-command, full README, man page

After each phase is complete, write tests for the phase and run them. Once they pass, proceed to the next phase.

---

## Known Constraints and Pitfalls

- **No public token counter**: You cannot proactively check if a turn will overflow the context window. You must catch the error reactively. Design `ContextManager` to handle this gracefully from day one.
- **Session object is not reusable after reset**: When trimming history, construct a new `LanguageModelSession` — do not attempt to mutate an existing one.
- **Model availability is not stable**: Even if available on launch, the model can be reclaimed by the OS under memory pressure. Every `send()` call must be wrapped in retry logic.
- **readline and Swift concurrency don't mix easily**: `readline()` is a blocking C call. Run it on a background thread with `Task.detached` or in a `DispatchQueue`, then bridge back to the async context. Do not call it on the main actor.
- **Streaming to a non-TTY**: If stdout is a pipe, disable the spinner entirely (spinner goes to stderr, but confirm this is not leaking). The model's streamed output should still flow, as piped consumers generally handle streamed text fine.
- **Apple Intelligence availability is region- and account-gated**: The availability check at startup is necessary but not sufficient — document this limitation prominently in the README so users don't think they have a bug.

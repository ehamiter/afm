import Foundation
#if os(macOS)
import FoundationModels
#endif

let version = "0.1.0"

// MARK: - Argument Parsing

struct Args {
    var prompt: String? = nil
    var resume: String?? = nil          // nil = not requested, .some(nil) = most recent, .some(id) = specific
    var listSessions: Bool = false
    var configPath: String? = nil
    var showVersion: Bool = false
    var showHelp: Bool = false
    var noSave: Bool = false
}

func parseArgs(_ argv: [String]) -> Args {
    var args = Args()
    var i = 1
    while i < argv.count {
        switch argv[i] {
        case "-p", "--prompt":
            i += 1
            if i < argv.count { args.prompt = argv[i] }
        case "--resume":
            i += 1
            if i < argv.count && !argv[i].hasPrefix("-") {
                args.resume = .some(argv[i])
            } else {
                args.resume = .some(nil)
                i -= 1
            }
        case "--list-sessions":
            args.listSessions = true
        case "--no-save":
            args.noSave = true
        case "--config":
            i += 1
            if i < argv.count { args.configPath = argv[i] }
        case "--version":
            args.showVersion = true
        case "--help", "-h":
            args.showHelp = true
        default:
            break
        }
        i += 1
    }
    return args
}

func printUsage() {
    print("""
    USAGE:
      afm                          Start interactive session
      afm -p <prompt>              One-shot mode
      afm --resume                 Resume most recent saved session
      afm --resume <session-id>    Resume a specific session
      afm --list-sessions          List saved sessions
      afm --no-save                Run without persisting the session
      afm --config <path>          Use an alternate config file
      afm --version                Print version and exit
      afm --help                   Print usage and exit

    One-shot examples:
      afm -p "What is the capital of France?"
      echo "translate to Spanish: hello world" | afm
      afm -p "summarize this" < file.txt
    """)
}

// MARK: - Availability Check

#if os(macOS)
@available(macOS 26.0, *)
func checkModelAvailability() -> Bool {
    if case .available = SystemLanguageModel.default.availability {
        return true
    }
    return false
}

@available(macOS 26.0, *)
func availabilityErrorMessage() -> String {
    guard case .unavailable(let reason) = SystemLanguageModel.default.availability else {
        return ""
    }
    switch reason {
    case .deviceNotEligible:
        return """
            Error: This device does not support Apple Intelligence.
            Apple Intelligence requires an iPhone 16, iPad with A17 Pro or M1+, or Apple Silicon Mac.
            """
    case .appleIntelligenceNotEnabled:
        return """
            Error: Apple Intelligence is not enabled.
            Go to System Settings → Apple Intelligence & Siri to turn it on.
            """
    case .modelNotReady:
        return """
            Error: Apple Intelligence model is still downloading.
            Please wait for the download to complete and try again.
            """
    default:
        return "Error: Apple Intelligence model is unavailable."
    }
}

// MARK: - One-Shot Mode

@available(macOS 26.0, *)
func runOneShot(prompt: String, config: Config, initialTurns: [Turn] = []) async {
    let isaTTY = isatty(STDOUT_FILENO) != 0
    do {
        let session = try AFMSession(config: config, initialTurns: initialTurns, isaTTY: isaTTY)
        _ = try await session.send(prompt)
    } catch AFMError.cancelled {
        // User cancelled
    } catch {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

// MARK: - Entry Point

@available(macOS 26.0, *)
func afmMain() async {
    let args = parseArgs(CommandLine.arguments)

    if args.showVersion {
        print("afm \(version)")
        exit(0)
    }

    if args.showHelp {
        printUsage()
        exit(0)
    }

    // Load config
    let config = loadConfig(path: args.configPath)

    // Check model availability
    guard checkModelAvailability() else {
        fputs(availabilityErrorMessage() + "\n", stderr)
        fputs("Note: availability is also region- and account-gated.\n", stderr)
        exit(1)
    }

    let historyStore = HistoryStore(sessionsDir: config.sessionsDir)

    // --list-sessions
    if args.listSessions {
        printSessionTable(historyStore.listSessions())
        exit(0)
    }

    // --resume
    var initialTurns: [Turn] = []
    if let resumeArg = args.resume {
        let record: SessionRecord?
        if let id = resumeArg {
            record = historyStore.load(id: id)
            if record == nil {
                fputs("Error: Session '\(id)' not found.\n", stderr)
                exit(1)
            }
        } else {
            record = historyStore.mostRecent()
            if record == nil {
                fputs("No saved sessions to resume.\n", stderr)
                exit(1)
            }
        }
        if let r = record {
            initialTurns = r.turns
            print("Resuming session '\(r.id)' (\(r.turns.count) turns).")
        }
    }

    // Detect TTY
    let isTTY = isatty(STDIN_FILENO) != 0

    // Apply --no-save override
    var mutableConfig = config
    if args.noSave { mutableConfig.saveSessions = false }

    // One-shot mode: -p flag or piped stdin
    if let prompt = args.prompt {
        var finalPrompt = prompt
        if !isTTY {
            var stdinContent = ""
            while let line = readLine(strippingNewline: false) {
                stdinContent += line
            }
            let piped = stdinContent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piped.isEmpty {
                finalPrompt += "\n\n" + piped
            }
        }
        await runOneShot(prompt: finalPrompt, config: mutableConfig, initialTurns: initialTurns)
        exit(0)
    }

    if !isTTY {
        // Read from stdin
        var stdinContent = ""
        while let line = readLine(strippingNewline: false) {
            stdinContent += line
        }
        let prompt = stdinContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty {
            await runOneShot(prompt: prompt, config: config, initialTurns: initialTurns)
        }
        exit(0)
    }

    // Interactive REPL
    let stdoutIsaTTY = isatty(STDOUT_FILENO) != 0

    do {
        let repl = try REPL(config: config, initialTurns: initialTurns, isaTTY: stdoutIsaTTY)

        // Set up signal handling
        setupSignals {
            // Save session on exit
            Task {
                let turns = await repl.session.turns()
                if !turns.isEmpty && config.saveSessions {
                    let record = SessionRecord(
                        id: repl.sessionID,
                        createdAt: repl.createdAt,
                        systemPrompt: config.systemPrompt,
                        turns: turns
                    )
                    repl.historyStore.save(record: record)
                }
                exit(0)
            }
        }

        await repl.run()
    } catch {
        fputs("Fatal error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

// Run
if #available(macOS 26.0, *) {
    Task {
        await afmMain()
    }
    RunLoop.main.run()
} else {
    fputs("Error: afm requires macOS 26 (Tahoe) or later.\n", stderr)
    exit(1)
}
#else
fputs("Error: afm is only supported on macOS 26 (Tahoe) or later.\n", stderr)
exit(1)
#endif

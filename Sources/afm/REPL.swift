#if os(macOS)
import Foundation
import FoundationModels

/// The interactive REPL loop.
@available(macOS 26.0, *)
final class REPL: @unchecked Sendable {
    let config: Config
    let session: AFMSession
    let historyStore: HistoryStore
    var sessionID: String
    var createdAt: String
    let isaTTY: Bool
    private var lastHistoryEntry: String = ""

    init(config: Config, initialTurns: [Turn] = [], isaTTY: Bool) throws {
        self.config = config
        self.isaTTY = isaTTY
        self.session = try AFMSession(config: config, initialTurns: initialTurns, isaTTY: isaTTY)
        self.historyStore = HistoryStore(sessionsDir: config.sessionsDir)
        let info = makeSessionInfo()
        self.sessionID = info.id
        self.createdAt = info.createdAt
    }

    func run() async {
        // Print greeting
        printGreeting()

        // Set up readline history
        let historyFilePath = config.historyFile
        setupReadlineHistory(path: historyFilePath)

        // Main loop
        while true {
            let promptStr = isaTTY ? "\n\(Term.prompt)\(config.promptSymbol)\(Term.reset) " : "\n\(config.promptSymbol) "

            // Use C readline() so arrow keys, history navigation, and word-jump work.
            // readline() returns nil on EOF (Ctrl-D).
            guard let cLine = readline(promptStr) else {
                // EOF — clean exit
                await saveSession()
                exit(0)
            }
            let line = String(cString: cLine)
            free(cLine)

            let input = line.trimmingCharacters(in: .whitespaces)
            guard !input.isEmpty else { continue }

            // Add to readline history
            addHistory(input)
            saveReadlineHistory(path: historyFilePath)

            // Handle meta-commands
            if input.hasPrefix("/") {
                let handled = await handleMetaCommand(input)
                if handled { continue }
            }

            // Send to model
            let task = Task<Void, Never> {
                do {
                    _ = try await session.send(input)
                } catch AFMError.cancelled {
                    // Return to prompt silently
                } catch AFMError.contextWindowFull {
                    fputs("\(Term.warning)\nContext window full. Use /reset to start a new session.\(Term.reset)\n", stderr)
                } catch AFMError.modelUnavailable {
                    fputs("\(Term.warning)\nModel unavailable. Try again or type /quit to exit.\(Term.reset)\n", stderr)
                } catch {
                    fputs("\(Term.warning)\nError: \(error.localizedDescription)\(Term.reset)\n", stderr)
                }
            }
            generationState.currentTask = task
            await task.value
            generationState.currentTask = nil
        }
    }

    private func printGreeting() {
        guard isaTTY else { return }   // don't pollute piped stdout
        var greeting = config.greeting
        if greeting.isEmpty { return }
        if let name = config.callMeByName {
            greeting = greeting.replacingOccurrences(of: "{name}", with: name)
        } else {
            greeting = greeting.replacingOccurrences(of: "{name}! ", with: "")
            greeting = greeting.replacingOccurrences(of: "{name}", with: "")
        }
        print(greeting)
    }

    private func handleMetaCommand(_ input: String) async -> Bool {
        let parts = input.split(separator: " ", maxSplits: 1).map(String.init)
        let command = parts[0].lowercased()
        let arg = parts.count > 1 ? parts[1] : nil

        switch command {
        case "/exit", "/quit":
            await saveSession()
            exit(0)

        case "/reset":
            await session.reset()
            fputs("\(Term.info)Session reset. Starting fresh.\(Term.reset)\n", stderr)
            return true

        case "/clear":
            // Erase screen, move cursor home — context is preserved.
            fputs("\u{1b}[2J\u{1b}[H", stdout)
            fflush(stdout)
            return true

        case "/save":
            if let n = arg {
                if n.contains("/") || n.contains("..") {
                    fputs("\(Term.warning)Invalid session name: must not contain '/' or '..'\(Term.reset)\n", stderr)
                    return true
                }
            }
            await saveSession(name: arg)
            return true

        case "/sessions":
            listSessions()
            return true

        case "/resume":
            guard let id = arg else {
                fputs("\(Term.warning)Usage: /resume <session-id>\(Term.reset)\n", stderr)
                return true
            }
            await resumeSession(id: id)
            return true

        case "/delete":
            guard let id = arg else {
                fputs("\(Term.warning)Usage: /delete <session-id>\(Term.reset)\n", stderr)
                return true
            }
            if historyStore.delete(id: id) {
                fputs("\(Term.info)Session '\(id)' deleted.\(Term.reset)\n", stderr)
            }
            return true

        case "/stats":
            await printStats()
            return true

        case "/undo", "/pop":
            if await session.popLastExchange() {
                fputs("\(Term.info)[undo] Last exchange removed.\(Term.reset)\n", stderr)
            } else {
                fputs("\(Term.warning)[undo] Nothing to undo.\(Term.reset)\n", stderr)
            }
            return true

        case "/config":
            printConfig()
            return true

        case "/help":
            printHelp()
            return true

        default:
            return false
        }
    }

    private func saveSession(name: String? = nil) async {
        guard config.saveSessions else { return }
        let turns = await session.turns()
        guard !turns.isEmpty else { return }
        let record = SessionRecord(
            id: name ?? sessionID,
            createdAt: createdAt,
            systemPrompt: config.systemPrompt,
            turns: turns
        )
        historyStore.save(record: record)
        if let name = name {
            fputs("\(Term.info)Session saved as '\(name)'.\(Term.reset)\n", stderr)
        }
    }

    private func listSessions() {
        printSessionTable(historyStore.listSessions())
    }

    private func resumeSession(id: String) async {
        guard let record = historyStore.load(id: id) else {
            fputs("\(Term.warning)Session '\(id)' not found.\(Term.reset)\n", stderr)
            return
        }
        // Inject prior turns and update session identity so auto-save uses the resumed ID.
        await session.reset()
        for turn in record.turns {
            await session.contextManager.append(role: turn.role, content: turn.content)
        }
        sessionID = record.id
        createdAt = record.createdAt
        fputs("\(Term.info)Resumed session '\(id)' with \(record.turns.count) turns.\(Term.reset)\n", stderr)
    }

    private func printConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }

    private func printStats() async {
        let turns = await session.turns()
        let exchangeCount = turns.count / 2
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let age: String
        if let startDate = formatter.date(from: createdAt) {
            let elapsed = Int(Date().timeIntervalSince(startDate))
            if elapsed < 60 { age = "\(elapsed)s" }
            else if elapsed < 3600 { age = "\(elapsed / 60)m" }
            else { age = "\(elapsed / 3600)h \((elapsed % 3600) / 60)m" }
        } else {
            age = "unknown"
        }
        fputs("\(Term.info)[stats] turns: \(turns.count) (\(exchangeCount) exchanges) | age: \(age) | strategy: \(config.contextWindowStrategy.rawValue)\(Term.reset)\n", stderr)
    }

    private func printHelp() {
        print("""
        Meta-commands (not sent to the model):
          /exit, /quit       Save session and exit
          /reset             Clear context and start fresh
          /clear             Erase the screen (context preserved)
          /save [name]       Save current session with optional name
          /sessions          List saved sessions (with turn count)
          /resume <id>       Resume a saved session
          /delete <id>       Delete a saved session from disk
          /stats             Show turn count, session age, and overflow strategy
          /undo              Remove the last user+assistant exchange
          /config            Print resolved configuration
          /help              Show this help
        """)
    }

    private func setupReadlineHistory(path: String) {
        // Ensure parent directory exists
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        read_history(path)
    }

    private func saveReadlineHistory(path: String) {
        write_history(path)
    }

    private func addHistory(_ line: String) {
        guard line != lastHistoryEntry else { return }
        add_history(line)
        lastHistoryEntry = line
    }
}
#endif

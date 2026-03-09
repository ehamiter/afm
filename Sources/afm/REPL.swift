#if os(macOS)
import Foundation
import FoundationModels

/// The interactive REPL loop.
@available(macOS 26.0, *)
struct REPL {
    let config: Config
    let session: AFMSession
    let historyStore: HistoryStore
    let sessionID: String
    let createdAt: String
    let isaTTY: Bool

    init(config: Config, initialTurns: [Turn] = [], isaTTY: Bool) throws {
        self.config = config
        self.isaTTY = isaTTY
        self.session = try AFMSession(config: config, initialTurns: initialTurns, isaTTY: isaTTY)
        self.historyStore = HistoryStore(sessionsDir: config.sessionsDir)
        self.sessionID = makeSessionID()
        self.createdAt = makeCreatedAt()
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
            print(promptStr, terminator: "")
            fflush(stdout)

            guard let line = readLine(strippingNewline: true) else {
                // EOF — clean exit
                await saveSession()
                exit(0)
            }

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
                    print("\nContext window full. Use /reset to start a new session.")
                } catch AFMError.modelUnavailable {
                    print("\nModel unavailable. Try again or type /quit to exit.")
                } catch {
                    print("\nError: \(error.localizedDescription)")
                }
            }
            generationState.currentTask = task
            await task.value
            generationState.currentTask = nil
        }
    }

    private func printGreeting() {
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
            print("Session reset. Starting fresh.")
            return true

        case "/save":
            await saveSession(name: arg)
            return true

        case "/sessions":
            listSessions()
            return true

        case "/resume":
            guard let id = arg else {
                print("Usage: /resume <session-id>")
                return true
            }
            await resumeSession(id: id)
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
        if name != nil {
            print("Session saved as '\(name!)'.")
        }
    }

    private func listSessions() {
        let sessions = historyStore.listSessions()
        if sessions.isEmpty {
            print("No saved sessions.")
            return
        }
        print(String(format: "%-30s %-25s %s", "ID", "Date", "First message"))
        print(String(repeating: "-", count: 80))
        for record in sessions {
            let firstMsg = record.turns.first(where: { $0.role == "user" })?.content ?? ""
            let truncated = firstMsg.count > 40 ? String(firstMsg.prefix(37)) + "..." : firstMsg
            print(String(format: "%-30s %-25s %s", record.id, record.createdAt, truncated))
        }
    }

    private func resumeSession(id: String) async {
        guard let record = historyStore.load(id: id) else {
            print("Session '\(id)' not found.")
            return
        }
        // Inject prior turns into the context manager so the next rebuild picks them up.
        await session.reset()
        for turn in record.turns {
            await session.contextManager.append(role: turn.role, content: turn.content)
        }
        print("Resumed session '\(id)' with \(record.turns.count) turns.")
    }

    private func printConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }

    private func printHelp() {
        print("""
        Meta-commands (not sent to the model):
          /exit, /quit       Save session and exit
          /reset             Clear context and start fresh
          /save [name]       Save current session with optional name
          /sessions          List saved sessions
          /resume <id>       Resume a saved session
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
        add_history(line)
    }
}
#endif

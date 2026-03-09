import Foundation

struct Config: Codable, Sendable {
    var systemPrompt: String = "You are a helpful assistant."
    var callMeByName: String? = nil
    var greeting: String = "Hi, {name}! What's up?"

    var model: String = "default"
    var temperature: Double = 0.7
    var maxResponseTokens: Int = 1024
    var guardrails: Bool = true

    var streamOutput: Bool = true
    var promptSymbol: String = "❯"
    var thinkingIndicator: Bool = true

    var contextWindowStrategy: ContextWindowStrategy = .sliding
    var contextWindowMaxTurns: Int = 20

    var historyFile: String = "~/.local/share/afm/readline_history"
    var saveSessions: Bool = true
    var sessionsDir: String = "~/.local/share/afm/sessions/"

    var tools: [String] = []

    enum CodingKeys: String, CodingKey {
        case systemPrompt = "system_prompt"
        case callMeByName = "call_me_by_name"
        case greeting
        case model
        case temperature
        case maxResponseTokens = "max_response_tokens"
        case guardrails
        case streamOutput = "stream_output"
        case promptSymbol = "prompt_symbol"
        case thinkingIndicator = "thinking_indicator"
        case contextWindowStrategy = "context_window_strategy"
        case contextWindowMaxTurns = "context_window_max_turns"
        case historyFile = "history_file"
        case saveSessions = "save_sessions"
        case sessionsDir = "sessions_dir"
        case tools
    }
}

// MARK: - Context window strategy

enum ContextWindowStrategy: String, Codable, Sendable {
    case sliding
    case truncate
    case summarize
    case error
}

func loadConfig(path: String? = nil) -> Config {
    let configPath: String
    if let path = path {
        configPath = expandTilde(path)
    } else {
        configPath = expandTilde("~/.config/afm/config.json")
    }

    guard FileManager.default.fileExists(atPath: configPath),
          let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)) else {
        return Config()
    }

    let decoder = JSONDecoder()
    do {
        var config = try decoder.decode(Config.self, from: data)
        // Expand tildes in path fields
        config.historyFile = expandTilde(config.historyFile)
        config.sessionsDir = expandTilde(config.sessionsDir)
        // Validate temperature
        if config.temperature < 0.0 || config.temperature > 1.0 {
            fputs("Warning: temperature \(config.temperature) out of range 0.0-1.0, clamping.\n", stderr)
            config.temperature = max(0.0, min(1.0, config.temperature))
        }
        return config
    } catch {
        fputs("Warning: Failed to parse config file at \(configPath): \(error.localizedDescription)\n", stderr)
        fputs("Falling back to default configuration.\n", stderr)
        return Config()
    }
}

func expandTilde(_ path: String) -> String {
    if path.hasPrefix("~/") {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/" + String(path.dropFirst(2))
    }
    return path
}

import Foundation
import FoundationModels

/// Manages conversation history and context window overflow recovery.
actor ContextManager {
    private(set) var turns: [Turn] = []
    let config: Config

    init(config: Config, initialTurns: [Turn] = []) {
        self.config = config
        self.turns = initialTurns
    }

    func append(role: String, content: String) {
        turns.append(Turn(role: role, content: content))
    }

    func reset() {
        turns = []
    }

    /// Apply the configured strategy when context window is exceeded.
    /// Returns true if recovery was possible and the caller should retry.
    @available(macOS 26.0, *)
    func handleOverflow(session: AFMSession, config: Config) async -> Bool {
        switch config.contextWindowStrategy {
        case "sliding":
            return applySlidingStrategy()
        case "truncate":
            return applyTruncateStrategy()
        case "summarize":
            return await applySummarizeStrategy()
        case "error":
            return false
        default:
            return applySlidingStrategy()
        }
    }

    private func applySlidingStrategy() -> Bool {
        guard turns.count > 2 else { return false }
        turns.removeFirst()
        enforceTurnCapInternal()
        return true
    }

    private func applyTruncateStrategy() -> Bool {
        guard turns.count > 2 else { return false }
        turns.removeFirst()
        return true
    }

    @available(macOS 26.0, *)
    private func applySummarizeStrategy() async -> Bool {
        guard turns.count > 2 else { return false }

        // Split: summarize oldest half, keep newer half
        let half = max(1, turns.count / 2)
        let toSummarize = Array(turns.prefix(half))
        let toKeep = Array(turns.suffix(from: half))

        // Build summarization prompt from old turns
        let transcript = toSummarize
            .map { "\($0.role): \($0.content)" }
            .joined(separator: "\n")
        let prompt = """
            Summarize the following conversation excerpt as concisely as possible, \
            preserving all key facts, decisions, and context that would be needed to continue naturally:

            \(transcript)
            """

        // Ephemeral session just for summarization — no tools, no special instructions
        let summarySession = LanguageModelSession(
            instructions: "You are a concise summarization assistant."
        )

        do {
            var summary = ""
            for try await chunk in summarySession.streamResponse(to: prompt) {
                summary += chunk
            }
            // summarySession is discarded here — it was only used for this one call

            // Replace oldest half with a synthetic prior-context framing exchange.
            // Using a neutral user prompt so the model treats the summary as established context.
            turns = [
                Turn(role: "user",      content: "What have we discussed so far?"),
                Turn(role: "assistant", content: summary),
            ] + toKeep

            return true
        } catch {
            // Summarization itself failed — fall back to sliding
            fputs("Warning: Summarization failed (\(error.localizedDescription)), falling back to sliding strategy.\n", stderr)
            return applySlidingStrategy()
        }
    }

    func enforceTurnCap() {
        enforceTurnCapInternal()
    }

    private func enforceTurnCapInternal() {
        let maxTurns = config.contextWindowMaxTurns * 2 // pairs: user + assistant
        if turns.count > maxTurns {
            turns = Array(turns.suffix(maxTurns))
        }
    }
}

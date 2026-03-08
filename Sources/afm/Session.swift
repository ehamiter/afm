import Foundation
import FoundationModels

/// Wraps LanguageModelSession with retry logic, error mapping, and history tracking.
@available(macOS 26.0, *)
actor AFMSession {
    private var session: LanguageModelSession
    private let config: Config
    let contextManager: ContextManager
    private let spinner: Spinner
    private let outputManager: OutputManager

    // Last known good transcript — used for efficient session reconstruction.
    // When overflow hits, the session is dead; we trim this and pass it to init(transcript:).
    private var lastTranscript: Transcript?

    init(config: Config, initialTurns: [Turn] = [], isaTTY: Bool) throws {
        self.config = config
        self.contextManager = ContextManager(config: config, initialTurns: initialTurns)
        self.spinner = Spinner()
        self.outputManager = OutputManager(config: config, isaTTY: isaTTY)
        self.session = AFMSession.makeSession(config: config)
    }

    private static func makeSession(config: Config) -> LanguageModelSession {
        LanguageModelSession(instructions: config.systemPrompt)
    }

    /// Send a user message, streaming the response. Returns the full assistant reply.
    func send(_ input: String) async throws -> String {
        await contextManager.append(role: "user", content: input)
        await contextManager.enforceTurnCap()

        if config.thinkingIndicator {
            await spinner.start()
        }

        var fullResponse = ""
        var firstToken = true

        do {
            let stream = session.streamResponse(to: input)
            for try await chunk in stream {
                if firstToken {
                    await spinner.stop()
                    firstToken = false
                }
                outputManager.printChunk(chunk)
                fullResponse += chunk
            }
            // Save transcript after a successful turn for use in future rebuilds
            lastTranscript = session.transcript
        } catch let error as LanguageModelSession.GenerationError {
            await spinner.stop()
            switch error {
            case .exceededContextWindowSize:
                let recovered = await contextManager.handleOverflow(
                    session: self,
                    config: config
                )
                if recovered {
                    try await rebuildSession()
                    return try await retryLast(input: input)
                } else {
                    throw AFMError.contextWindowFull
                }
            case .guardrailViolation:
                throw AFMError.modelError("Response blocked by Apple Intelligence content guardrails.")
            case .assetsUnavailable:
                throw AFMError.modelUnavailable
            case .rateLimited:
                throw AFMError.modelError("Request rate limited — please wait a moment and try again.")
            default:
                throw AFMError.modelError(error.localizedDescription)
            }
        } catch is CancellationError {
            await spinner.stop()
            throw AFMError.cancelled
        } catch {
            await spinner.stop()
            throw AFMError.modelError(error.localizedDescription)
        }

        await spinner.stop()

        if !fullResponse.isEmpty {
            outputManager.endResponse()
            await contextManager.append(role: "assistant", content: fullResponse)
        }

        return fullResponse
    }

    /// Rebuild the session from a trimmed transcript.
    /// Uses init(transcript:) so no turn replay is needed — the model gets exact prior context.
    func rebuildSession() async throws {
        if let transcript = lastTranscript {
            // Trim the transcript: keep instructions + newest entries that fit
            let trimmed = trimTranscript(transcript)
            self.session = LanguageModelSession(transcript: trimmed)
        } else {
            // No saved transcript yet (overflow on first turn) — start fresh
            self.session = AFMSession.makeSession(config: config)
        }
    }

    private func trimTranscript(_ transcript: Transcript) -> Transcript {
        // Partition entries: instructions first, then conversation entries
        var instructions: [Transcript.Entry] = []
        var conversation: [Transcript.Entry] = []

        for entry in transcript.entries {
            switch entry {
            case .instructions:
                instructions.append(entry)
            default:
                conversation.append(entry)
            }
        }

        // Drop the oldest quarter of conversation entries until we have headroom
        let dropCount = max(1, conversation.count / 4)
        let trimmed = Array(conversation.dropFirst(dropCount))

        var newEntries = instructions
        newEntries.append(contentsOf: trimmed)

        var newTranscript = transcript
        newTranscript.entries = newEntries
        return newTranscript
    }

    private func retryLast(input: String) async throws -> String {
        var fullResponse = ""
        var firstToken = true

        if config.thinkingIndicator {
            await spinner.start()
        }

        do {
            let stream = session.streamResponse(to: input)
            for try await chunk in stream {
                if firstToken {
                    await spinner.stop()
                    firstToken = false
                }
                outputManager.printChunk(chunk)
                fullResponse += chunk
            }
            lastTranscript = session.transcript
        } catch {
            await spinner.stop()
            throw AFMError.modelError(error.localizedDescription)
        }

        await spinner.stop()

        if !fullResponse.isEmpty {
            outputManager.endResponse()
            await contextManager.append(role: "assistant", content: fullResponse)
        }

        return fullResponse
    }

    func currentTranscript() -> Transcript? {
        session.transcript
    }

    func reset() {
        self.session = AFMSession.makeSession(config: config)
        self.lastTranscript = nil
        Task { await contextManager.reset() }
    }

    func turns() async -> [Turn] {
        await contextManager.turns
    }
}

enum AFMError: Error, LocalizedError {
    case contextWindowFull
    case cancelled
    case modelError(String)
    case modelUnavailable

    var errorDescription: String? {
        switch self {
        case .contextWindowFull:
            return "Context window is full. Use /reset to start a new session."
        case .cancelled:
            return "Generation cancelled."
        case .modelError(let msg):
            return "Model error: \(msg)"
        case .modelUnavailable:
            return "Apple Intelligence model assets are unavailable. Check that the model has finished downloading."
        }
    }
}

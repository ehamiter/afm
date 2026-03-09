#if os(macOS)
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
        await contextManager.append(role: .user, content: input)
        await contextManager.enforceTurnCap()

        if config.thinkingIndicator {
            await spinner.start()
        }

        var fullResponse = ""
        var firstToken = true
        var printedCount = 0   // characters actually sent to stdout
        var rtlMode = false    // true once RTL content is detected

        do {
            let stream = session.streamResponse(to: input)
            var accumulated = ""
            for try await snapshot in stream {
                if firstToken {
                    await spinner.stop()
                    outputManager.beginResponse()
                    firstToken = false
                }
                let text = snapshot.content
                let delta = String(text.dropFirst(accumulated.count))
                accumulated = text

                if !rtlMode {
                    if outputManager.streamOutput && containsRTL(delta) {
                        // Print only the LTR prefix of this chunk, save cursor, then
                        // buffer the rest — we'll reprint the suffix as one string.
                        let ltrPrefix = String(delta.prefix(while: { !isRTLChar($0) }))
                        outputManager.printChunk(ltrPrefix)
                        printedCount += ltrPrefix.count
                        outputManager.saveCursor()
                        rtlMode = true
                    } else {
                        outputManager.printChunk(delta)
                        printedCount += delta.count
                    }
                }
                // rtlMode: keep accumulating in fullResponse but don't print

                fullResponse = text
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
            if rtlMode {
                let suffix = String(fullResponse.dropFirst(printedCount))
                outputManager.restoreAndReprint(visualReorder(suffix))
            } else {
                outputManager.printFull(fullResponse)
            }
            await contextManager.append(role: .assistant, content: fullResponse)
        }

        return fullResponse
    }

    /// Rebuild the session from the saved transcript.
    /// Uses init(transcript:) so no turn replay is needed — the model gets exact prior context.
    func rebuildSession() async throws {
        if let transcript = lastTranscript {
            self.session = LanguageModelSession(transcript: transcript)
        } else {
            // No saved transcript yet (overflow on first turn) — start fresh
            self.session = AFMSession.makeSession(config: config)
        }
    }

    private func retryLast(input: String) async throws -> String {
        var fullResponse = ""
        var firstToken = true
        var printedCount = 0
        var rtlMode = false

        if config.thinkingIndicator {
            await spinner.start()
        }

        do {
            let stream = session.streamResponse(to: input)
            var accumulated = ""
            for try await snapshot in stream {
                if firstToken {
                    await spinner.stop()
                    outputManager.beginResponse()
                    firstToken = false
                }
                let text = snapshot.content
                let delta = String(text.dropFirst(accumulated.count))
                accumulated = text

                if !rtlMode {
                    if outputManager.streamOutput && containsRTL(delta) {
                        let ltrPrefix = String(delta.prefix(while: { !isRTLChar($0) }))
                        outputManager.printChunk(ltrPrefix)
                        printedCount += ltrPrefix.count
                        outputManager.saveCursor()
                        rtlMode = true
                    } else {
                        outputManager.printChunk(delta)
                        printedCount += delta.count
                    }
                }

                fullResponse = text
            }
            lastTranscript = session.transcript
        } catch {
            await spinner.stop()
            throw AFMError.modelError(error.localizedDescription)
        }

        await spinner.stop()

        if !fullResponse.isEmpty {
            if rtlMode {
                let suffix = String(fullResponse.dropFirst(printedCount))
                outputManager.restoreAndReprint(visualReorder(suffix))
            } else {
                outputManager.printFull(fullResponse)
            }
            await contextManager.append(role: .assistant, content: fullResponse)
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

    /// Remove the last user + assistant exchange from context.
    func popLastExchange() async -> Bool {
        await contextManager.popLastExchange()
    }
}

// MARK: - RTL detection and visual reordering

private func containsRTL(_ text: String) -> Bool {
    text.unicodeScalars.contains { isRTLScalar($0) }
}

private func isRTLChar(_ char: Character) -> Bool {
    char.unicodeScalars.contains { isRTLScalar($0) }
}

private func isRTLScalar(_ s: Unicode.Scalar) -> Bool {
    let v = s.value
    return (0x0590...0x05FF).contains(v)   // Hebrew
        || (0x0600...0x06FF).contains(v)   // Arabic (incl. Persian, Urdu)
        || (0x0750...0x077F).contains(v)   // Arabic Supplement
        || (0x08A0...0x08FF).contains(v)   // Arabic Extended-A
        || (0xFB1D...0xFB4F).contains(v)   // Hebrew Presentation Forms
        || (0xFB50...0xFDFF).contains(v)   // Arabic Presentation Forms-A
        || (0xFE70...0xFEFF).contains(v)   // Arabic Presentation Forms-B
}

/// Reorder text for display in an LTR-only terminal (no BiDi support).
/// Processes each line independently:
///   - Predominantly RTL lines: reverse run order + reverse chars in each RTL run.
///   - Predominantly LTR lines: reverse chars in each RTL run in place.
private func visualReorder(_ text: String) -> String {
    text.components(separatedBy: "\n")
        .map { visualReorderLine($0) }
        .joined(separator: "\n")
}

private func visualReorderLine(_ line: String) -> String {
    // Split into alternating RTL/LTR runs.
    typealias Run = (text: String, isRTL: Bool)
    var runs: [Run] = []
    var cur = ""
    var curIsRTL = false

    for ch in line {
        let rtl = isRTLChar(ch)
        if rtl != curIsRTL, !cur.isEmpty {
            runs.append((cur, curIsRTL))
            cur = ""
        }
        curIsRTL = rtl
        cur.append(ch)
    }
    if !cur.isEmpty { runs.append((cur, curIsRTL)) }

    let rtlCount = line.unicodeScalars.filter { isRTLScalar($0) }.count
    guard rtlCount > 0 else { return line }

    let predominantlyRTL = rtlCount * 2 > line.unicodeScalars.count

    if predominantlyRTL {
        // Reverse run order and reverse chars within each RTL run.
        return runs.reversed().map { $0.isRTL ? String($0.text.reversed()) : $0.text }.joined()
    } else {
        // LTR context: only reverse chars within RTL runs, keep run order.
        return runs.map { $0.isRTL ? String($0.text.reversed()) : $0.text }.joined()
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
#endif

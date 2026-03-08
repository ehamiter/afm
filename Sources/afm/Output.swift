import Foundation

/// Manages streaming output and the thinking spinner.
final class OutputManager: Sendable {
    let streamOutput: Bool
    let thinkingIndicator: Bool
    let isaTTY: Bool

    init(config: Config, isaTTY: Bool) {
        self.streamOutput = config.streamOutput
        self.thinkingIndicator = config.thinkingIndicator
        self.isaTTY = isaTTY
    }

    func printChunk(_ chunk: String) {
        if streamOutput {
            print(chunk, terminator: "")
            fflush(stdout)
        }
    }

    func printFull(_ text: String) {
        if !streamOutput {
            print(text)
        } else {
            // Already streamed; just ensure newline
            print()
        }
    }

    func endResponse() {
        print()
    }
}

/// A simple spinner that writes to stderr.
actor Spinner {
    private let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
    private var task: Task<Void, Never>?
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        var idx = 0
        task = Task {
            while !Task.isCancelled {
                let frame = self.frames[idx % self.frames.count]
                fputs("\r\(frame) ", stderr)
                idx += 1
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            // Clear spinner line
            fputs("\r  \r", stderr)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        running = false
        fputs("\r  \r", stderr)
    }
}

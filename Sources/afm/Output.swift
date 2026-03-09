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

    /// Save the current cursor position (VT100 DEC save).
    /// Called just before we stop streaming due to RTL content, so we can
    /// restore here and reprint the RTL suffix as a complete string.
    func saveCursor() {
        guard isaTTY else { return }
        fputs("\u{1b}7", stdout)
        fflush(stdout)
    }

    /// Restore cursor to the saved position, erase to end of screen, then
    /// print `text` as a single unit so the terminal's BiDi algorithm has
    /// complete context to render RTL correctly.
    func restoreAndReprint(_ text: String) {
        if isaTTY {
            fputs("\u{1b}8\u{1b}[J", stdout)
            fflush(stdout)
        }
        print(text)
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
        }
    }

    func stop() async {
        guard running else { return }
        running = false
        guard let t = task else { return }
        task = nil
        t.cancel()
        await t.value
        fputs("\r  \r", stderr)
    }
}

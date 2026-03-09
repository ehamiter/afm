import Foundation

// MARK: - ANSI Terminal Styling

enum Term {
    static let reset    = "\u{1b}[0m"
    static let bold     = "\u{1b}[1m"
    static let boldOff  = "\u{1b}[22m"
    static let prompt   = "\u{1b}[1;36m"   // bold cyan — user prompt symbol
    static let response = "\u{1b}[32m"     // green — model response text
    static let info     = "\u{1b}[2m"      // dim — system/status notices
    static let warning  = "\u{1b}[33m"     // yellow — warnings
}

// MARK: - Output Manager

/// Manages streaming output, inline markdown rendering, and the thinking spinner.
final class OutputManager: @unchecked Sendable {
    let streamOutput: Bool
    let thinkingIndicator: Bool
    let isaTTY: Bool

    // Stateful markdown parser — tracks across streaming chunks.
    private var markdownBuf = ""
    private var inBold = false

    init(config: Config, isaTTY: Bool) {
        self.streamOutput = config.streamOutput
        self.thinkingIndicator = config.thinkingIndicator
        self.isaTTY = isaTTY
    }

    /// Call before the first chunk of a response to emit the response color.
    func beginResponse() {
        guard isaTTY else { return }
        markdownBuf = ""
        inBold = false
        fputs(Term.response, stdout)
        fflush(stdout)
    }

    func printChunk(_ chunk: String) {
        if streamOutput {
            let out = isaTTY ? processMarkdown(chunk) : chunk
            fputs(out, stdout)
            fflush(stdout)
        }
    }

    func printFull(_ text: String) {
        if !streamOutput {
            // Strip a trailing newline so print()'s implicit \n doesn't double-space.
            let normalized = text.hasSuffix("\n") ? String(text.dropLast()) : text
            if isaTTY { fputs(Term.response, stdout) }
            print(normalized)
            if isaTTY { fputs(Term.reset, stdout) }
        } else {
            // Already streamed; reset color + newline.
            if isaTTY { fputs(Term.reset, stdout) }
            print()
        }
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
            fputs("\u{1b}8\u{1b}[J\(Term.response)", stdout)
            fflush(stdout)
            print(renderMarkdownFull(text))
            fputs(Term.reset, stdout)
        } else {
            print(text)
        }
    }

    // MARK: - Markdown Rendering

    /// Stateful per-chunk processor for streaming mode.
    /// Converts **bold** markers to ANSI codes, tracking state across chunk boundaries.
    private func processMarkdown(_ text: String) -> String {
        var out = ""
        for ch in text {
            if ch == "*" {
                markdownBuf.append(ch)
                if markdownBuf == "**" {
                    out += inBold ? Term.boldOff : Term.bold
                    inBold.toggle()
                    markdownBuf = ""
                }
                // Single "*": buffer and wait for next character.
            } else {
                if !markdownBuf.isEmpty {
                    out += markdownBuf
                    markdownBuf = ""
                }
                out.append(ch)
            }
        }
        return out
    }

    /// Renders **bold** markers in a complete string (used for RTL reprint path).
    private func renderMarkdownFull(_ text: String) -> String {
        var result = ""
        var bold = false
        var buf = ""
        for ch in text {
            if ch == "*" {
                buf.append(ch)
                if buf == "**" {
                    result += bold ? Term.boldOff : Term.bold
                    bold.toggle()
                    buf = ""
                }
            } else {
                if !buf.isEmpty { result += buf; buf = "" }
                result.append(ch)
            }
        }
        result += buf
        if bold { result += Term.boldOff }
        return result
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

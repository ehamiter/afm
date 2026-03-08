#if os(macOS)
import Foundation
import FoundationModels
import AppKit

// MARK: - Shell Tool

@available(macOS 26.0, *)
struct ShellTool: Tool {
    let name = "run_shell"
    let description = "Run a shell command and return its stdout. Always ask the user before running."

    @Generable
    struct Arguments {
        @Guide(description: "The shell command to execute")
        var command: String
    }

    func call(arguments: Arguments) async throws -> String {
        let command = arguments.command
        print("\nThe model wants to run the following shell command:")
        print("  \(command)")
        print("Allow? [y/N]: ", terminator: "")
        fflush(stdout)

        guard let response = readLine(strippingNewline: true),
              response.lowercased() == "y" else {
            return "Command execution denied by user."
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "Failed to run command: \(error.localizedDescription)"
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        var result = String(data: outData, encoding: .utf8) ?? ""
        if let errStr = String(data: errData, encoding: .utf8), !errStr.isEmpty {
            result += "\nstderr: \(errStr)"
        }
        return result.isEmpty ? "(no output)" : result
    }
}

// MARK: - Clipboard Tool

@available(macOS 26.0, *)
struct ClipboardTool: Tool {
    let name = "read_clipboard"
    let description = "Read the current contents of the system clipboard."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        let contents = NSPasteboard.general.string(forType: .string) ?? ""
        return contents.isEmpty ? "(clipboard is empty)" : contents
    }
}
#endif

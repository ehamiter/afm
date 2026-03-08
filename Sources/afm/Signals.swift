import Foundation

/// Shared cancellable generation task reference.
final class GenerationState: @unchecked Sendable {
    private let lock = NSLock()
    private var _currentTask: Task<Void, Never>?

    var currentTask: Task<Void, Never>? {
        get { lock.withLock { _currentTask } }
        set { lock.withLock { _currentTask = newValue } }
    }
}

let generationState = GenerationState()

func setupSignals(saveAndExit: @escaping @Sendable () -> Void) {
    // Ignore default SIGINT/SIGTERM so DispatchSource can handle them
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)

    let sigintSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    sigintSource.setEventHandler {
        if let task = generationState.currentTask {
            task.cancel()
            generationState.currentTask = nil
            fputs("\n", stderr)
        } else {
            saveAndExit()
        }
    }
    sigintSource.resume()

    let sigtermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    sigtermSource.setEventHandler {
        saveAndExit()
    }
    sigtermSource.resume()

    // Keep sources alive
    _ = sigintSource
    _ = sigtermSource
}

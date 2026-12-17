import Foundation

struct ProcessResult: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
}

enum ProcessRunnerError: LocalizedError {
    case launch(String), timedOut(TimeInterval), cancelled

    var errorDescription: String? {
        switch self {
        case .launch(let message): return message
        case .timedOut(let seconds): return "The command timed out after \(Int(seconds)) seconds."
        case .cancelled: return "The operation was cancelled."
        }
    }
}

enum ProcessRunner {
    static let defaultOutputLimit = 4 * 1024 * 1024

    static func run(_ executable: String, arguments: [String], currentDirectory: URL? = nil, environment: [String: String]? = nil, timeout: TimeInterval? = nil, outputLimit: Int = defaultOutputLimit) throws -> ProcessResult {
        try run(executable, arguments: arguments, currentDirectory: currentDirectory, environment: environment, timeout: timeout, outputLimit: outputLimit, cancellation: nil)
    }

    private static func run(_ executable: String, arguments: [String], currentDirectory: URL?, environment: [String: String]?, timeout: TimeInterval?, outputLimit: Int, cancellation: ProcessCancellationToken?) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        if let environment { process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new } }
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let output = ProcessOutputCollector(limit: outputLimit)
        let drains = ProcessPipeDrains(stdout: out.fileHandleForReading, stderr: err.fileHandleForReading, output: output)
        drains.start()
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        cancellation?.attach(process)
        do { try process.run() } catch { cancellation?.detach(); drains.stop(); throw ProcessRunnerError.launch(error.localizedDescription) }
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while finished.wait(timeout: .now() + 0.1) == .timedOut {
            if cancellation?.isCancelled == true {
                terminate(process, finished: finished); cancellation?.detach(); drains.finish(); throw ProcessRunnerError.cancelled
            }
            if let deadline, Date() >= deadline {
                terminate(process, finished: finished); cancellation?.detach(); drains.finish(); throw ProcessRunnerError.timedOut(timeout ?? 0)
            }
        }
        cancellation?.detach()
        drains.finish()
        return ProcessResult(
            status: process.terminationStatus,
            stdout: String(decoding: output.stdout, as: UTF8.self),
            stderr: String(decoding: output.stderr, as: UTF8.self)
        )
    }

    static func runAsync(_ executable: String, arguments: [String], currentDirectory: URL? = nil, environment: [String: String]? = nil, timeout: TimeInterval? = nil, outputLimit: Int = defaultOutputLimit) async throws -> ProcessResult {
        let cancellation = ProcessCancellationToken()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await Task.detached(priority: .userInitiated) {
                try run(executable, arguments: arguments, currentDirectory: currentDirectory, environment: environment, timeout: timeout, outputLimit: outputLimit, cancellation: cancellation)
            }.value
        } onCancel: { cancellation.cancel() }
    }

    private static func terminate(_ process: Process, finished: DispatchSemaphore) {
        if process.isRunning { process.terminate() }
        if finished.wait(timeout: .now() + 1) == .timedOut, process.isRunning { process.interrupt(); _ = finished.wait(timeout: .now() + 1) }
    }

}

private final class ProcessCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func attach(_ process: Process) { lock.withLock { self.process = process; if cancelled, process.isRunning { process.terminate() } } }
    func detach() { lock.withLock { process = nil } }
    func cancel() { lock.withLock { cancelled = true; if let process, process.isRunning { process.terminate() } } }
}

private final class ProcessOutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var storedStdout = Data()
    private var storedStderr = Data()
    init(limit: Int) { self.limit = max(1_024, limit) }
    func appendStdout(_ data: Data) { lock.withLock { if storedStdout.count < limit { storedStdout.append(data.prefix(limit - storedStdout.count)) } } }
    func appendStderr(_ data: Data) { lock.withLock { if storedStderr.count < limit { storedStderr.append(data.prefix(limit - storedStderr.count)) } } }
    var stdout: Data { lock.withLock { storedStdout } }
    var stderr: Data { lock.withLock { storedStderr } }
}

private final class ProcessPipeDrains: @unchecked Sendable {
    private let stdout: FileHandle
    private let stderr: FileHandle
    private let output: ProcessOutputCollector
    private let group = DispatchGroup()
    private let stdoutCompletion = DrainCompletion()
    private let stderrCompletion = DrainCompletion()

    init(stdout: FileHandle, stderr: FileHandle, output: ProcessOutputCollector) {
        self.stdout = stdout; self.stderr = stderr; self.output = output
    }

    func start() {
        group.enter(); group.enter()
        stdout.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let data = handle.availableData
            if data.isEmpty { complete(handle: handle, gate: stdoutCompletion) }
            else { output.appendStdout(data) }
        }
        stderr.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let data = handle.availableData
            if data.isEmpty { complete(handle: handle, gate: stderrCompletion) }
            else { output.appendStderr(data) }
        }
    }

    func finish() {
        if group.wait(timeout: .now() + 2) == .timedOut { stop() }
        _ = group.wait(timeout: .now() + 1)
    }

    func stop() {
        complete(handle: stdout, gate: stdoutCompletion)
        complete(handle: stderr, gate: stderrCompletion)
    }

    private func complete(handle: FileHandle, gate: DrainCompletion) {
        guard gate.claim() else { return }
        handle.readabilityHandler = nil
        group.leave()
    }
}

private final class DrainCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    func claim() -> Bool { lock.withLock { if completed { return false }; completed = true; return true } }
}

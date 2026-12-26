import Foundation

struct ProcessResult {
    let status: Int32
    let output: String
    let error: String
}

/// Runs a command-line tool and waits for it. Cancelling the task (Escape, Stop) ends the tool too.
enum ProcessRunner {
    static func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" + (env["PATH"].map { ":\($0)" } ?? "")
        process.environment = env
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try process.run()
            if Task.isCancelled { process.terminate() }  // cancelled between the check and the start
            // read while it runs: a full pipe would otherwise block the tool forever
            async let outText = readAll(out)
            async let errText = readAll(err)
            let (o, e) = await (outText, errText)
            process.waitUntilExit()
            if Task.isCancelled || process.terminationReason == .uncaughtSignal { throw CancellationError() }
            return ProcessResult(status: process.terminationStatus, output: o, error: e)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private static func readAll(_ pipe: Pipe) async -> String {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                done.resume(returning: String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            }
        }
    }
}

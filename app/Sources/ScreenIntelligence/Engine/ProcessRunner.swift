import Foundation

struct ProcessResult {
    let status: Int32
    let output: String
    let error: String
}

/// Runs a command-line tool and waits for it. Cancelling the task (Escape, Stop) or running out of time ends the tool too.
enum ProcessRunner {
    static func run(_ executable: String, _ arguments: [String], timeout: Double) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" + (env["PATH"].map { ":\($0)" } ?? "")
        env["AGY_QUIET"] = "1"  // Gemini's tool: no finish sound or ping
        process.environment = env
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try process.run()
            if Task.isCancelled { process.terminate() }  // cancelled between the check and the start
            let started = Date.now
            let limit = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
            defer { limit.cancel() }
            // read while it runs: a full pipe would otherwise block the tool forever
            async let outText = readAll(out)
            async let errText = readAll(err)
            let (o, e) = await (outText, errText)
            process.waitUntilExit()
            try Task.checkCancellation()
            if process.terminationReason == .uncaughtSignal {
                let tool = (executable as NSString).lastPathComponent
                throw ModelError(Date.now.timeIntervalSince(started) >= timeout ? "\(tool) took too long to answer." : "\(tool) quit unexpectedly.")
            }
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

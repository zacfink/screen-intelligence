import Foundation

/// Carries out one planned step with `desk`, which finds the target, clicks or types, and checks the screen changed.
enum DeskRunner {
    enum Outcome: Equatable {
        case done
        case opened(String)  // an app came to the front: later steps happen there
        case needsConfirmation
        case failed(String)
    }

    static func run(step: String, app: String, confirmed: Bool) async throws -> Outcome {
        let desk = FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin/desk"
        guard FileManager.default.isExecutableFile(atPath: desk) else {
            return .failed("desk isn't installed at ~/.local/bin/desk (see the README's Setup)")
        }
        if let name = appToOpen(step) {
            let r = try await ProcessRunner.run(desk, ["open", name])
            let problem = (r.output + r.error).trimmingCharacters(in: .whitespacesAndNewlines)
            return r.status == 0 && problem.isEmpty ? .opened(name) : .failed(problem.isEmpty ? "Couldn't open \(name)" : problem)
        }
        if isRisky(step) && !confirmed { return .needsConfirmation }
        let r = try await ProcessRunner.run(desk, ["do", step, "--app", app, "--steps", "4"] + (confirmed ? ["--user-confirmed"] : []))
        return parse(r.output + "\n" + r.error)
    }

    /// `open app "Notes"` -> Notes
    static func appToOpen(_ step: String) -> String? {
        guard let m = step.wholeMatch(of: #/(?i)\s*(?:open|launch|switch to)\s+(?:the\s+)?app\s+["“]([^"”]+)["”]\.?\s*/#) else { return nil }
        return String(m.1)
    }

    /// Steps that always need a yes first. desk checks again with its own model and can ask for more.
    static func isRisky(_ step: String) -> Bool {
        if step.contains(#/(?i)^\s*type\b/#) { return false }  // typing the word "send" sends nothing
        return step.contains(#/(?i)\b(send|submit|delete|remove|erase|trash|empty|pay|buy|purchase|order|book|post|publish|share|confirm|apply|sign|unsubscribe|install|quit|log\s?out)\b/#)
            || step.contains(#/(?i)\+(return|enter|backspace)\b/#)
    }

    /// desk always exits 0 and says what happened in words: a "done:" line, or the reason it stopped.
    static func parse(_ text: String) -> Outcome {
        let lines = text.split(separator: "\n").map(String.init)
        if lines.contains(where: { $0.hasPrefix("done: ") }) { return .done }
        if text.contains("it looks like sending/submitting/deleting") { return .needsConfirmation }
        let reason = lines.first { $0.contains(#/^(Stopped|Step \d|Ran out|Jev is stuck)/#) } ?? lines.last { !$0.hasPrefix(" ") }
        return .failed(reason ?? "desk said nothing back")
    }

    static func selfTest() {
        precondition(appToOpen("open app \"Notes\"") == "Notes")
        precondition(appToOpen("Open the app “TextEdit”.") == "TextEdit")
        precondition(appToOpen("open \"https://example.com\"") == nil && appToOpen("click Open") == nil)
        precondition(isRisky("Click the Send button") && isRisky("press cmd+return") && isRisky("click \"Delete\""))
        precondition(!isRisky("type \"please send this\"") && !isRisky("click the Search field") && !isRisky("press return"))
        precondition(parse("1. x → clicked · 1s\ndone: 1 steps in 1 moves\nnow: Notes") == .done)
        precondition(parse("Stopped before step 1 (x): it looks like sending/submitting/deleting (risky 0.90); that's Zac's call\nnow: Mail") == .needsConfirmation)
        precondition(parse("Jev is stuck on step 1 (x): it needs a person\nnow: Notes\n  # done: hi") == .failed("Jev is stuck on step 1 (x): it needs a person"))
        precondition((try? PlanParser.extractSteps(from: "```json\n{\"steps\": [\"open app \\\"Notes\\\"\"]}\n```", maxSteps: 5)) == ["open app \"Notes\""])
        print("selftest ok")
    }
}

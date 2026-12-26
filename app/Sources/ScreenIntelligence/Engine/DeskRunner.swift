import Foundation

/// Carries out one step with `desk`, which finds the target, clicks or types, and checks that it worked.
enum DeskRunner {
    enum Outcome: Equatable {
        case done
        case opened(String)  // an app came to the front: the next steps happen there
        case needsConfirmation
        case failed(String)
    }

    private static let desk = FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin/desk"

    static func run(_ step: String, in app: String, confirmed: Bool) async throws -> Outcome {
        guard FileManager.default.isExecutableFile(atPath: desk) else {
            throw ModelError("desk isn't installed at ~/.local/bin/desk. The README's Setup has the steps.")
        }
        do {
            if let name = appToOpen(step) {
                let r = try await ProcessRunner.run(desk, ["open", name], timeout: 20)
                let problem = (r.output + r.error).trimmingCharacters(in: .whitespacesAndNewlines)
                return r.status == 0 && problem.isEmpty ? .opened(name) : .failed(problem.isEmpty ? "couldn't open \(name)" : problem)
            }
            if let page = pageToOpen(step) {  // a new tab, so nothing already open is replaced
                let r = try await ProcessRunner.run("/usr/bin/open", ["-a", "Safari", page], timeout: 20)
                guard r.status == 0 else { return .failed(r.error) }
                try await Task.sleep(for: .seconds(2.5))
                return .opened("Safari")
            }
            guard isKnownForm(step) else {
                return .failed("nothing was done: write it as open app \"Name\", open \"https://...\", click the ..., type \"words in quotes\", press ... or scroll down")
            }
            if isRisky(step, in: app) && !confirmed { return .needsConfirmation }
            let r = try await ProcessRunner.run(
                desk, ["do", step, "--one-step", "--app", app, "--steps", "4"] + (confirmed ? ["--user-confirmed"] : []), timeout: 60)
            return parse(r.output + "\n" + r.error)
        } catch let slow as ModelError {
            return .failed(slow.localizedDescription)
        }
    }

    /// The window's buttons, fields and text, as lines the model can read.
    static func elements(of app: String) async -> String {
        let r = try? await ProcessRunner.run(desk, ["ui", app], timeout: 15)
        return String((r?.output ?? "").prefix(6000))
    }

    /// desk guesses at a step it doesn't recognise, by clicking what looks closest. `open "Notes"` once clicked through
    /// the Dock, so anything that isn't plainly one of these is sent back to be rewritten.
    static func isKnownForm(_ step: String) -> Bool {
        step.wholeMatch(of: #/(?is)\s*(((double|right)[- ]?)?click|choose|pick|select|check|uncheck|press|scroll)\s+\S.*/#) != nil
            || step.wholeMatch(of: #/(?is)\s*type\s+["“].*["”]\.?\s*/#) != nil
    }

    /// `open app "Notes"` or `open "Notes"` -> Notes
    static func appToOpen(_ step: String) -> String? {
        let named = step.wholeMatch(of: #/(?i)\s*(?:open|launch|switch to)\s+(?:the\s+)?app\s+["“]?([^"”]+?)["”]?\.?\s*/#)?.1
        let quoted = step.wholeMatch(of: #/(?i)\s*(?:open|launch|switch to)\s+["“]([^"”:\/]+)["”]\.?\s*/#)?.1
        return (named ?? quoted).map(String.init)
    }

    /// `open "https://example.com"` -> the address. Only web pages, never files or other apps' links.
    static func pageToOpen(_ step: String) -> String? {
        guard let m = step.wholeMatch(of: #/(?i)\s*(?:open|go to)\s+["“]?(https?:\/\/[^"”\s]+)["”]?\.?\s*/#) else { return nil }
        return String(m.1)
    }

    /// Steps that always need a yes first. desk checks again with its own model and can ask for more.
    static func isRisky(_ step: String, in app: String) -> Bool {
        let typing = step.contains(#/(?i)^\s*type\b/#)
        // a command can do anything, so nothing is typed or run in a terminal without a yes
        if app.contains(#/(?i)^(terminal|iterm.*|warp|ghostty|kitty|alacritty|wezterm|script editor)$/#) {
            return typing || step.contains(#/(?i)\b(return|enter)\b/#)
        }
        if typing { return false }  // typing the word "send" sends nothing
        return step.contains(#/(?i)\b(send|submit|delete|remove|erase|trash|empty|discard|replace|overwrite|don.t save|pay|buy|purchase|order|checkout|book|reserve|post|publish|share|confirm|apply|agree|sign|subscribe|unsubscribe|transfer|install|uninstall|reset|quit|log\s?out|shut\s?down|restart)\b/#)
            || step.contains(#/(?i)(\+|⌘)\s*(return|enter|backspace|delete|q|w)\b/#)
    }

    /// desk always exits 0 and says what happened in words: a "done:" line, or the reason it stopped.
    static func parse(_ text: String) -> Outcome {
        let lines = text.split(separator: "\n").map(String.init)
        if lines.contains(where: { $0.hasPrefix("done: ") }) { return .done }
        if text.contains("it looks like sending/submitting/deleting") { return .needsConfirmation }
        let reason = lines.first { $0.contains(#/^(Stopped|Step \d|Ran out|Jev is stuck)/#) } ?? lines.last { !$0.hasPrefix(" ") } ?? "nothing happened"
        // "Step 1 (click X) failed: why" -> "why"
        return .failed(reason.replacing(#/^(Stopped before step \d+|Stopped at step \d+|Step \d+|Jev is stuck on step \d+) \(.*\)( failed)?: /#, with: ""))
    }
}

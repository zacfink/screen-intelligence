import Foundation

/// ScreenIntelligence --selftest: the run loop, the parser and the safety rules, with a fake model and screen.
@MainActor
enum SelfTest {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1; print("FAILED: \(what)") }
    }

    /// Runs a request against scripted model answers. `act` says what each step does.
    static func play(_ answers: [String], maxSteps: Int = 40, yes: Bool = false,
                     act: @escaping (String, Bool) -> DeskRunner.Outcome = { _, _ in .done }) async -> (end: Agent.Ending?, did: [String], prompts: [String]) {
        var left = answers, did: [String] = [], prompts: [String] = []
        let agent = Agent(
            look: { Agent.Look(app: $0) },
            ask: { prompt, _ in prompts.append(prompt); return left.count > 1 ? left.removeFirst() : left[0] },
            act: { step, app, confirmed in did.append("\(app): \(step)"); return act(step, confirmed) },
            confirm: { _, _ in yes }, onChange: { _, _ in })
        return (try? await agent.run("test", startingIn: "Finder", maxSteps: maxSteps), did, prompts)
    }

    static func run() async -> Bool {
        let finish = #"{"done": true, "say": "All set.", "steps": []}"#
        var r = await play([#"{"steps": ["open app \"Notes\"", "press cmd+n"]}"#, finish]) { step, _ in
            DeskRunner.appToOpen(step).map { .opened($0) } ?? .done
        }
        check(r.end == .done("All set.") && r.did == ["Finder: open app \"Notes\"", "Notes: press cmd+n"], "plain run, following the app")

        r = await play([#"{"steps": ["click Foo", "press a"]}"#, #"{"steps": ["press b"]}"#, finish]) { step, _ in
            step == "click Foo" ? .failed("no Foo here") : .done
        }
        check(r.did == ["Finder: click Foo", "Finder: press b"], "a failed step drops the rest and looks again")
        check(r.prompts[1].contains("click Foo: FAILED, no Foo here"), "the model hears why it failed")

        r = await play([#"{"steps": ["click Foo"]}"#, #"{"steps": ["click Bar"]}"#]) { _, _ in .failed("nope") }
        check(r.end == .stopped("I got stuck. nope") && r.did.count == 4, "four failures in a row stop it")
        r = await play([#"{"steps": ["scroll down"]}"#])
        check(r.did.count == 3 && r.end != .done("Done."), "the same plan over and over stops it")
        var n = 0
        r = await play([#"{"steps": ["a", "b"]}"#, #"{"steps": ["c", "d"]}"#, #"{"steps": ["e", "f"]}"#], maxSteps: 5) { _, _ in n += 1; return .done }
        check(n == 5, "the step limit holds")

        r = await play([#"{"steps": ["click Send"]}"#, finish]) { _, ok in ok ? .done : .needsConfirmation }
        check(r.did.count == 1 && r.end == .stopped("OK, I left that. Everything before it is done."), "no means no")
        r = await play([#"{"steps": ["click Send"]}"#, finish], yes: true) { _, ok in ok ? .done : .needsConfirmation }
        check(r.did.count == 2 && r.end == .done("All set."), "yes runs that step once")

        r = await play(["hello?"])
        check(r.prompts.count == 2 && r.did.isEmpty, "nonsense gets one retry")
        r = await play([#"{"steps": [], "done": false, "say": "You need to log in."}"#])
        check(r.end == .stopped("You need to log in."), "it can say what it needs")

        let stopped = Task { @MainActor in
            await play([#"{"steps": ["press a"]}"#]) { _, _ in withUnsafeCurrentTask { $0?.cancel() }; return .done }
        }
        r = await stopped.value
        check(r.end == nil && r.did.count == 1, "stopping ends it before the next step")

        check(Prompt.parse("Sure!\n```json\n{\"steps\": [\"type \\\"a {b} c\\\"\"]}\n```")?.steps == ["type \"a {b} c\""], "fences and chatter")
        check(Prompt.parse(#"{"steps": ["type \"one\ntwo\""]}"#)?.steps == ["type \"one\ntwo\""], "new lines in text")
        check(Prompt.parse(#"{"steps": ["type \"one\\ntwo\""]}"#)?.steps == ["type \"one\ntwo\""], "new lines escaped twice")
        check(Prompt.parse("{\"other\": 1}") == nil && Prompt.parse("") == nil, "not an answer")

        check(DeskRunner.appToOpen("Open the app “TextEdit”.") == "TextEdit" && DeskRunner.appToOpen("open app Notes") == "Notes", "app names")
        check(DeskRunner.appToOpen("click Open") == nil, "a click is not an app")
        check(DeskRunner.appToOpen(#"open "Notes""#) == "Notes", "an app by its name alone")
        for good in ["click the Save button", "double-click report", "type \"a\nb\"", "press cmd+n", "scroll down", #"choose "Resume""#] {
            check(DeskRunner.isKnownForm(good), "known: \(good)")
        }
        for vague in ["type TextEdit", "open the File menu", "make a haiku", "Notes", "click"] {
            check(!DeskRunner.isKnownForm(vague), "sent back: \(vague)")
        }
        check(DeskRunner.pageToOpen(#"open "https://a.com/?q=b""#) == "https://a.com/?q=b", "web pages")
        check(DeskRunner.pageToOpen(#"open "file:///etc/hosts""#) == nil, "only web pages")
        for step in ["Click the Send button", "press cmd+return", "press cmd + delete", "click \"Don't Save\"", "press cmd+q", "press cmd+w", "click Empty Trash"] {
            check(DeskRunner.isRisky(step, in: "Mail"), "asks first: \(step)")
        }
        for step in ["type \"please send this\"", "click the Search field", "press return", "press cmd+n"] {
            check(!DeskRunner.isRisky(step, in: "Notes"), "doesn't ask: \(step)")
        }
        check(DeskRunner.isRisky("type \"ls\"", in: "Terminal") && DeskRunner.isRisky("press return", in: "iTerm2"), "terminals always ask")
        check(DeskRunner.parse("1. x → clicked\ndone: 1 steps in 1 moves\nnow: Notes") == .done, "desk done")
        check(DeskRunner.parse("Stopped before step 1 (x): it looks like sending/submitting/deleting (risky 0.90)") == .needsConfirmation, "desk asks")
        check(DeskRunner.parse("Step 1 (click (a) b) failed: no such thing\nnow: Notes\n  # done: hi") == .failed("no such thing"), "desk failed")

        check(Screen.blank.count > 100, "a blank picture when there's no window")

        let answers = [("y", 1, false), ("n", 1, false), ("y", 0.2, false), ("y", 1, true), ("a", 1, false), ("\r", 1, false)]
            .map { AppState.answer($0.0, after: $0.1, isRepeat: $0.2) }
        check(answers == [true, false, nil, nil, nil, nil], "only a deliberate Y says yes")

        let slow = Date.now
        do { _ = try await ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.3); check(false, "timeout") } catch {
            check(Date.now.timeIntervalSince(slow) < 2 && !(error is CancellationError), "a stuck tool is ended")
        }
        print(failures == 0 ? "selftest ok" : "\(failures) failed")
        return failures == 0
    }
}

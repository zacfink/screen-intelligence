import Foundation

struct Step: Identifiable, Equatable {
    enum Status { case active, done, failed }
    let id: Int
    let label: String
    var status: Status
    var note = ""
}

/// What the model sends back: the next few steps, or the end of the job.
struct Reply: Equatable {
    var steps: [String] = []
    var done = false
    var say = ""
}

/// Works on a request the way a person would: look, do a few steps, look again, change course if something failed.
/// Everything outside (screen, model, mouse, the person's yes) comes in as a closure, so the self-test can fake it.
@MainActor
final class Agent {
    struct Look {
        var app: String
        var elements = ""
        var jpeg = Data()
    }

    enum Ending: Equatable {
        case done(String)
        case stopped(String)
    }

    let look: (String) async throws -> Look
    let ask: (String, Data) async throws -> String
    let act: (_ step: String, _ app: String, _ confirmed: Bool) async throws -> DeskRunner.Outcome
    let confirm: (_ step: String, _ app: String) async -> Bool
    let onChange: ([Step], _ thinking: Bool) -> Void

    init(look: @escaping (String) async throws -> Look,
         ask: @escaping (String, Data) async throws -> String,
         act: @escaping (String, String, Bool) async throws -> DeskRunner.Outcome,
         confirm: @escaping (String, String) async -> Bool,
         onChange: @escaping ([Step], Bool) -> Void) {
        self.look = look
        self.ask = ask
        self.act = act
        self.confirm = confirm
        self.onChange = onChange
    }

    func run(_ request: String, startingIn firstApp: String, maxSteps: Int) async throws -> Ending {
        var app = firstApp
        var steps: [Step] = []
        var failuresInARow = 0, badReplies = 0, repeats = 0
        var lastBatch: [String] = []

        while true {
            try Task.checkCancellation()
            onChange(steps, true)
            let seen = try await look(app)
            app = seen.app
            let raw = try await ask(Prompt.next(request: request, look: seen, steps: steps), seen.jpeg)
            try Task.checkCancellation()

            guard let reply = Prompt.parse(raw) else {
                badReplies += 1
                if badReplies == 2 { return .stopped("The model didn't answer in a way I can use. Try again, or pick another model in Settings.") }
                continue
            }
            badReplies = 0
            if reply.steps.isEmpty {
                if reply.done { return .done(reply.say.isEmpty ? "Done." : reply.say) }
                return .stopped(reply.say.isEmpty ? "I couldn't find a way to do that." : reply.say)
            }
            repeats = reply.steps == lastBatch ? repeats + 1 : 0
            if repeats == 3 { return .stopped("I kept trying the same thing without getting further: \(reply.steps[0])") }
            lastBatch = reply.steps

            batch: for label in reply.steps.prefix(6) {
                if steps.count >= maxSteps { return .stopped("Stopped after \(maxSteps) steps. Press Return to carry on from here.") }
                steps.append(Step(id: steps.count, label: label, status: .active))
                let i = steps.count - 1
                var confirmed = false
                while true {
                    try Task.checkCancellation()
                    onChange(steps, false)
                    switch try await act(label, app, confirmed) {
                    case .opened(let name):
                        app = name
                        fallthrough
                    case .done:
                        steps[i].status = .done
                        failuresInARow = 0
                        continue batch
                    case .needsConfirmation where !confirmed:
                        confirmed = await confirm(label, app)
                        try Task.checkCancellation()
                        if !confirmed {
                            steps[i].status = .failed
                            onChange(steps, true)  // not acting: that would hand the keyboard away
                            return .stopped("OK, I left that. Everything before it is done.")
                        }
                    case .needsConfirmation:
                        steps[i].note = "it needs a person to do it"
                    case .failed(let reason):
                        steps[i].note = reason
                    }
                    if !steps[i].note.isEmpty {
                        steps[i].status = .failed
                        failuresInARow += 1
                        if failuresInARow == 4 { return .stopped("I got stuck. \(steps[i].note)") }
                        break batch  // look again and find another way
                    }
                }
            }
        }
    }
}

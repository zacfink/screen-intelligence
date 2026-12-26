import AppKit
import Observation

enum Phase: Equatable {
    case idle
    case thinking
    case acting
    case confirming
    case done
    case stopped
}

@MainActor
@Observable
final class AppState {
    var request = ""
    private(set) var phase: Phase = .idle {
        didSet {
            if phase == .confirming { quietSince = .now }
            if phase != oldValue { onPhaseChanged?(phase) }
        }
    }
    private(set) var steps: [Step] = []
    private(set) var message = ""  // the one line under the box
    var showSteps = false

    // Settings. API keys live in the Keychain, never here.
    var provider: ModelProvider {
        didSet {
            UserDefaults.standard.set(provider.rawValue, forKey: "si.provider")
            if provider != oldValue { model = provider.models[0] }
        }
    }
    var model: String { didSet { UserDefaults.standard.set(model, forKey: "si.modelName") } }
    var baseURL: String { didSet { UserDefaults.standard.set(baseURL, forKey: "si.customBaseURL") } }
    var maxSteps: Int { didSet { UserDefaults.standard.set(maxSteps, forKey: "si.maxSteps") } }
    var shortcut: HotkeyShortcut {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: "si.summonShortcut")
            onShortcutChanged?(shortcut)
        }
    }

    @ObservationIgnored var onPhaseChanged: ((Phase) -> Void)?
    @ObservationIgnored var onShortcutChanged: ((HotkeyShortcut) -> Void)?
    @ObservationIgnored var onOpenSettings: (() -> Void)?
    @ObservationIgnored var onPanelHeight: ((CGFloat) -> Void)?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var runNumber = 0  // a stopped run can still be finishing: its updates are ignored
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?

    init() {
        let saved = UserDefaults.standard
        let provider = saved.string(forKey: "si.provider").flatMap(ModelProvider.init) ?? .signedInCLI
        self.provider = provider
        model = saved.string(forKey: "si.modelName") ?? provider.models[0]
        baseURL = saved.string(forKey: "si.customBaseURL") ?? ""
        maxSteps = saved.integer(forKey: "si.maxSteps") > 0 ? saved.integer(forKey: "si.maxSteps") : 40
        shortcut = saved.data(forKey: "si.summonShortcut").flatMap { try? JSONDecoder().decode(HotkeyShortcut.self, from: $0) } ?? .defaultSummon
    }

    var isRunning: Bool { [.thinking, .acting, .confirming].contains(phase) }
    var hasRequest: Bool { !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// desk pressing Escape for a step must not count as the person stopping the run.
    var isPressingEscape: Bool {
        phase == .acting && steps.last?.label.contains(#/(?i)\besc(ape)?\b/#) == true
    }

    func start() {
        guard hasRequest, !isRunning else { return }
        let key = provider.needsKey ? KeychainStore.load(for: provider.keychainAccount) ?? "" : ""
        if provider.needsKey && provider != .openAICompatible && key.isEmpty {
            return finish(.stopped, "Add your \(provider.name) in Settings first.")
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            finish(.stopped, "Turn on both permissions in Settings first.")
            onOpenSettings?()
            return
        }

        runNumber += 1
        let run = runNumber, request = request
        let client = ModelClient(provider: provider, model: model, baseURL: baseURL, key: key)
        steps = []
        phase = .thinking
        message = "Looking at the screen…"

        let agent = Agent(
            look: Self.look,
            ask: { try await client.ask($0, jpeg: $1) },
            act: { try await DeskRunner.run($0, in: $1, confirmed: $2) },
            confirm: { [weak self] step, app in
                guard let self, run == self.runNumber else { return false }
                self.message = "\(step.prefix(1).uppercased() + step.dropFirst()), in \(app)?"
                self.phase = .confirming
                return await withCheckedContinuation { self.answer = $0 }
            },
            onChange: { [weak self] steps, thinking in
                guard let self, run == self.runNumber else { return }
                self.steps = steps
                self.message = thinking ? (steps.isEmpty ? "Looking at the screen…" : "Checking the screen…") : steps.last?.label ?? ""
                self.phase = thinking ? .thinking : .acting
            })

        let maxSteps = maxSteps
        task = Task { [weak self] in
            let ending: Agent.Ending
            do {
                ending = try await agent.run(request, startingIn: Screen.frontApp()?.localizedName ?? "Finder", maxSteps: maxSteps)
            } catch {
                ending = .stopped(error.localizedDescription)
            }
            guard let self, run == self.runNumber else { return }  // stopped by the person: already shown
            switch ending {
            case .done(let say): self.finish(.done, say)
            case .stopped(let say): self.finish(.stopped, say)
            }
        }
    }

    static func look(_ app: String) async throws -> Agent.Look {
        let front = Screen.frontApp() ?? NSWorkspace.shared.runningApplications.first { $0.localizedName == app }
        let name = front?.localizedName ?? app
        async let elements = DeskRunner.elements(of: name)
        async let picture = Screen.capture(front)
        return try await Agent.Look(app: name, elements: elements, jpeg: picture)
    }

    @ObservationIgnored private var quietSince = Date.distantFuture

    /// Y or N while it's asking. A key counts only after a short pause, so words meant for another app can't say yes.
    func answerKey(_ key: String, isRepeat: Bool = false, at now: Date = .now) -> Bool {
        guard phase == .confirming else { return false }
        let pause = now.timeIntervalSince(quietSince)
        quietSince = now
        if let yes = Self.answer(key, after: pause, isRepeat: isRepeat) { confirm(yes) }
        return true
    }

    nonisolated static func answer(_ key: String, after pause: TimeInterval, isRepeat: Bool) -> Bool? {
        guard pause > 0.8, !isRepeat else { return nil }
        return ["y": true, "n": false][key]
    }

    func confirm(_ yes: Bool) {
        answer?.resume(returning: yes)
        answer = nil
    }

    /// Escape, the stop button, or hiding the panel mid-run.
    func stop() {
        guard isRunning else { return }
        runNumber += 1
        task?.cancel()
        confirm(false)
        if steps.last?.status == .active { steps[steps.count - 1].status = .failed }
        finish(.stopped, "Stopped. Nothing else will happen.")
    }

    func clear() {
        guard !isRunning else { return }
        steps = []
        message = ""
        request = ""
        showSteps = false
        phase = .idle
    }

    private func finish(_ end: Phase, _ say: String) {
        message = say
        phase = end
    }
}

import AppKit
import Carbon
import Foundation
import Observation

struct HotkeyShortcut: Equatable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier flags (controlKey, optionKey, cmdKey, shiftKey)

    static let defaultSummon = HotkeyShortcut(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | optionKey)
    )

    var keycaps: [String] {
        var caps: [String] = []
        if modifiers & UInt32(controlKey) != 0 { caps.append("⌃") }
        if modifiers & UInt32(optionKey) != 0 { caps.append("⌥") }
        if modifiers & UInt32(shiftKey) != 0 { caps.append("⇧") }
        if modifiers & UInt32(cmdKey) != 0 { caps.append("⌘") }
        caps.append(Self.keyName(for: keyCode))
        return caps
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Escape: return "Esc"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        default: return "Key\(keyCode)"
        }
    }
}

enum RunPhase: Equatable {
    case idle
    case planning
    case running(stepIndex: Int)
    case awaitingConfirmation(prompt: String)
    case done
    case stopped
}

enum GlowState: Equatable {
    case hidden
    case working(appName: String)
    case done(appName: String)
    case stopped
}

struct TargetWindowInfo: Equatable {
    let appName: String
    let frame: CGRect // AppKit screen coordinates (bottom-left origin)
    let windowNumber: Int
}

@MainActor
@Observable
final class AppState {
    // Prompt & run state
    var promptText: String = ""
    var phase: RunPhase = .idle {
        didSet { if phase != oldValue { onPhaseChanged?(phase) } }
    }
    var steps: [PlanStep] = []
    var visibleStepCount: Int = 0
    var actionLead: String = "Action:"
    var actionText: String = "Waiting for a request"

    // Target window & glow
    var targetWindow: TargetWindowInfo?
    var glowState: GlowState = .hidden

    // Settings (persisted in UserDefaults, never API keys)
    var provider: ModelProviderKind {
        didSet {
            UserDefaults.standard.set(provider.rawValue, forKey: "si.provider")
            if modelName.isEmpty || !provider.suggestedModels.contains(modelName) {
                modelName = provider.suggestedModels.first ?? ""
            }
            if customBaseURL.isEmpty {
                customBaseURL = provider.defaultBaseURL
            }
            refreshKeyPreview()
        }
    }

    var modelName: String {
        didSet { UserDefaults.standard.set(modelName, forKey: "si.modelName") }
    }

    var customBaseURL: String {
        didSet { UserDefaults.standard.set(customBaseURL, forKey: "si.customBaseURL") }
    }

    var maxSteps: Int {
        didSet { UserDefaults.standard.set(maxSteps, forKey: "si.maxSteps") }
    }

    var summonShortcut: HotkeyShortcut {
        didSet {
            if let data = try? JSONEncoder().encode(summonShortcut) {
                UserDefaults.standard.set(data, forKey: "si.summonShortcut")
            }
            onShortcutChanged?(summonShortcut)
        }
    }

    var keyLast4: String?

    // Callbacks wired by AppDelegate
    var onOpenSettings: (() -> Void)?
    var onOpenPermissions: (() -> Void)?
    var onHidePanel: (() -> Void)?
    var onShortcutChanged: ((HotkeyShortcut) -> Void)?
    var onGlowUpdated: ((TargetWindowInfo?, GlowState) -> Void)?

    var onPhaseChanged: ((RunPhase) -> Void)?
    var onPanelHeight: ((CGFloat) -> Void)?
    var findTargetWindow: (() -> TargetWindowInfo?)?

    private var runTask: Task<Void, Never>?
    private var confirmation: CheckedContinuation<Bool, Never>?

    /// True while desk itself is pressing Escape, so it isn't taken as you stopping the run.
    var isPressingEscape: Bool {
        if case .running(let i) = phase { return steps[i].label.contains(#/(?i)\besc(ape)?\b/#) }
        return false
    }

    init() {
        let savedProvider = UserDefaults.standard.string(forKey: "si.provider")
            .flatMap(ModelProviderKind.init(rawValue:)) ?? .signedInCLI
        self.provider = savedProvider
        self.modelName = UserDefaults.standard.string(forKey: "si.modelName")
            ?? savedProvider.suggestedModels.first ?? "gem"
        self.customBaseURL = UserDefaults.standard.string(forKey: "si.customBaseURL")
            ?? savedProvider.defaultBaseURL
        let savedMax = UserDefaults.standard.integer(forKey: "si.maxSteps")
        self.maxSteps = savedMax > 0 ? savedMax : 20

        if let data = UserDefaults.standard.data(forKey: "si.summonShortcut"),
           let decoded = try? JSONDecoder().decode(HotkeyShortcut.self, from: data) {
            self.summonShortcut = decoded
        } else {
            self.summonShortcut = .defaultSummon
        }

        refreshKeyPreview()
    }

    var isRunActive: Bool {
        switch phase {
        case .planning, .running, .awaitingConfirmation:
            return true
        case .idle, .done, .stopped:
            return false
        }
    }

    var showTray: Bool {
        phase != .idle
    }

    var doneCount: Int {
        steps.filter { $0.status == .done }.count
    }

    var progressFraction: Double {
        guard !steps.isEmpty else { return 0 }
        return Double(doneCount) / Double(steps.count)
    }

    var phaseTitle: String {
        switch phase {
        case .idle: return "Ready"
        case .planning: return "Planning steps…"
        case .running(let idx): return "Working on step \(idx + 1) of \(max(steps.count, 1))"
        case .awaitingConfirmation: return "Waiting for your confirmation"
        case .done: return "Task complete"
        case .stopped: return "Stopped"
        }
    }

    var shortModelLabel: String {
        if modelName.isEmpty { return provider.displayName }
        if modelName.count > 18 {
            return String(modelName.prefix(16)) + "…"
        }
        return modelName
    }

    func refreshKeyPreview() {
        keyLast4 = KeychainStore.last4(for: provider.keychainAccount)
    }

    func saveAPIKey(_ key: String) {
        _ = KeychainStore.save(key: key, for: provider.keychainAccount)
        refreshKeyPreview()
    }

    func clearAPIKey() {
        KeychainStore.delete(for: provider.keychainAccount)
        refreshKeyPreview()
    }

    func resetRun() {
        runTask?.cancel()
        runTask = nil
        answerConfirmation(false)
        phase = .idle
        steps = []
        visibleStepCount = 0
        actionLead = "Action:"
        actionText = "Waiting for a request"
        glowState = .hidden
        onGlowUpdated?(nil, .hidden)
    }

    func stopRun() {
        guard isRunActive else { return }
        runTask?.cancel()
        runTask = nil
        answerConfirmation(false)
        for i in steps.indices where steps[i].status == .active {
            steps[i].status = .stopped
        }
        phase = .stopped
        actionLead = "Stopped."
        actionText = "No more clicks or typing."
        glowState = .stopped
        onGlowUpdated?(targetWindow, .stopped)
    }

    /// Does the planned steps one at a time with desk. Anything that sends, deletes or pays waits for a yes first.
    private func carryOut(startingIn firstApp: String) async throws {
        var app = firstApp
        for i in steps.indices {
            let label = steps[i].label
            steps[i].status = .active
            var confirmed = false
            while true {
                try Task.checkCancellation()
                phase = .running(stepIndex: i)
                actionLead = "Action:"
                actionText = label
                switch try await DeskRunner.run(step: label, app: app, confirmed: confirmed) {
                case .done:
                    steps[i].status = .done
                    glowFrontWindow(app)
                case .opened(let name):
                    app = name
                    steps[i].status = .done
                    glowFrontWindow(app)
                case .needsConfirmation where !confirmed:
                    confirmed = await askToConfirm(label)
                    try Task.checkCancellation()
                    if confirmed { continue }
                    fail(step: i, "You said no to: \(label)")
                    return
                case .needsConfirmation:
                    fail(step: i, "desk still wouldn't do: \(label)")
                    return
                case .failed(let reason):
                    fail(step: i, reason)
                    return
                }
                break
            }
        }
        phase = .done
        actionLead = "Done."
        actionText = "\(steps.count) steps in \(app)."
        glowState = .done(appName: app)
        onGlowUpdated?(targetWindow, glowState)
    }

    /// After every step: a new window can take a moment to appear, and steps can move to another one.
    private func glowFrontWindow(_ app: String) {
        guard let window = findTargetWindow?() else { return }
        targetWindow = window
        glowState = .working(appName: app)
        onGlowUpdated?(window, glowState)
    }

    private func fail(step i: Int, _ reason: String) {
        steps[i].status = .stopped
        phase = .stopped
        actionLead = "Stopped."
        actionText = reason
        glowState = .stopped
        onGlowUpdated?(targetWindow, .stopped)
    }

    private func askToConfirm(_ step: String) async -> Bool {
        phase = .awaitingConfirmation(prompt: step)
        actionLead = "OK to do this?"
        actionText = step
        return await withCheckedContinuation { confirmation = $0 }
    }

    func answerConfirmation(_ yes: Bool) {
        confirmation?.resume(returning: yes)
        confirmation = nil
    }

    /// Captures a screenshot (without our own windows), asks the chosen model for the steps, then does them.
    func startRun(target: TargetWindowInfo?) {
        runTask?.cancel()
        let cleaned = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        let appName = target?.appName ?? "Your Screen"
        self.targetWindow = target

        let apiKey = KeychainStore.load(for: provider.keychainAccount) ?? ""
        let isLocalEndpoint = provider == .openAICompatible &&
            (customBaseURL.contains("localhost") || customBaseURL.contains("127.0.0.1"))
        if provider.requiresAPIKey && !isLocalEndpoint && apiKey.isEmpty {
            steps = []
            visibleStepCount = 0
            phase = .stopped
            actionLead = "Key needed."
            actionText = "Add a \(provider.displayName) key in Settings, or switch to Signed-in CLI."
            glowState = .stopped
            onGlowUpdated?(target, .stopped)
            return
        }

        let config = ModelConfiguration(
            provider: provider,
            model: modelName,
            baseURL: provider == .openAICompatible ? customBaseURL : provider.defaultBaseURL,
            apiKey: apiKey,
            maxSteps: maxSteps
        )
        let activeProvider = provider.makeProvider()
        let fullPrompt = PlanPrompts.planningPrompt(
            userRequest: cleaned,
            targetAppName: target?.appName,
            maxSteps: maxSteps
        )

        steps = []
        visibleStepCount = 0
        phase = .planning
        actionLead = "Action:"
        actionText = "Capturing your screen…"
        glowState = .working(appName: appName)
        onGlowUpdated?(target, .working(appName: appName))

        runTask = Task { @MainActor in
            do {
                let captured = try await ScreenCapturer.captureMainDisplayExcludingSelf()
                try Task.checkCancellation()

                actionText = "Asking \(shortModelLabel) to plan steps…"
                let plannedLabels = try await activeProvider.plan(
                    prompt: fullPrompt,
                    screenshotPNG: captured.jpegData,
                    config: config
                )
                try Task.checkCancellation()

                steps = plannedLabels.enumerated().map { idx, label in
                    PlanStep(index: idx + 1, label: label, status: .pending)
                }

                for i in 1...steps.count {
                    try Task.checkCancellation()
                    visibleStepCount = i
                    try await Task.sleep(for: .milliseconds(120))
                }

                try await carryOut(startingIn: target?.appName ?? "Finder")
            } catch is CancellationError {
                // Escape already updated UI via stopRun()
            } catch {
                phase = .stopped
                actionLead = "Error."
                actionText = error.localizedDescription
                glowState = .stopped
                onGlowUpdated?(target, .stopped)
            }
        }
    }

    /// Stage 1: scripted demo run that animates the step tray and target window glow.
    func startScriptedDemoRun(target: TargetWindowInfo?) {
        runTask?.cancel()
        let cleaned = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            promptText = "Draft a post about the Screen Intelligence release and schedule it for tomorrow morning."
        }

        let appName = target?.appName ?? "Frontmost Window"
        self.targetWindow = target

        let scriptedSteps: [(label: String, actions: [String])] = [
            ("Focus \(appName)", ["Bringing \(appName) to the front…", "Reading the screen…"]),
            ("Find the target input field", ["Looking for the field…", "Moving the pointer to the field…"]),
            ("Click into it and type the draft", ["Clicking into the field…", "Typing the draft…"]),
            ("Finish and verify the result", ["Checking the updated screen…", "Confirming everything looks right…"])
        ]

        steps = scriptedSteps.enumerated().map { idx, item in
            PlanStep(index: idx + 1, label: item.label, status: .pending)
        }
        visibleStepCount = 0
        phase = .planning
        actionLead = "Action:"
        actionText = "Reading your screen…"
        glowState = .working(appName: appName)
        onGlowUpdated?(target, .working(appName: appName))

        runTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(450))
                try Task.checkCancellation()
                actionText = "Planning the steps…"

                // Reveal steps one by one like the mockup
                for i in 1...scriptedSteps.count {
                    try await Task.sleep(for: .milliseconds(240))
                    try Task.checkCancellation()
                    visibleStepCount = i
                }

                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()

                // Walk through each step
                for i in 0..<scriptedSteps.count {
                    try Task.checkCancellation()
                    phase = .running(stepIndex: i)
                    steps[i].status = .active
                    actionLead = "Action:"
                    actionText = scriptedSteps[i].actions[0]

                    try await Task.sleep(for: .milliseconds(950))
                    try Task.checkCancellation()

                    actionText = scriptedSteps[i].actions[1]
                    try await Task.sleep(for: .milliseconds(950))
                    try Task.checkCancellation()

                    steps[i].status = .done
                }

                phase = .done
                actionLead = "Done."
                actionText = "Demo complete in \(appName)."
                glowState = .done(appName: appName)
                onGlowUpdated?(target, .done(appName: appName))
            } catch {
                // Cancelled via Escape or Stop button; stopRun() already updated UI.
            }
        }
    }
}

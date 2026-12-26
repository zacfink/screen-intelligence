import AppKit

/// Run without the panel, for testing from a terminal:  ScreenIntelligence --ask "what's in the front window?"
/// Uses the saved model (or add: -si.modelName claude). Anything that needs a yes is answered no.
@MainActor
enum CommandLineMode {
    nonisolated static func finish(_ work: @escaping @MainActor () async -> Bool) {
        Task { @MainActor in exit(await work() ? 0 : 1) }
        RunLoop.main.run()
    }

    static func ask(_ request: String) async -> Bool {
        let state = AppState(), started = Date.now
        let client = ModelClient(provider: state.provider, model: state.model, baseURL: state.baseURL,
                                 key: KeychainStore.load(for: state.provider.keychainAccount) ?? "")
        var shown = 0, rounds = 0
        let agent = Agent(
            look: AppState.look,
            ask: { rounds += 1; return try await client.ask($0, jpeg: $1) },
            act: { step, app, confirmed in
                let outcome = try await DeskRunner.run(step, in: app, confirmed: confirmed)
                shown += 1
                print("  \(shown). [\(app)] \(step) -> \(outcome)")
                return outcome
            },
            confirm: { step, app in print("  ? \(step), in \(app): answered no"); return false },
            onChange: { _, _ in })
        do {
            let ending = try await agent.run(request, startingIn: Screen.frontApp()?.localizedName ?? "Finder", maxSteps: state.maxSteps)
            print("\(ending)\n  \(rounds) looks, \(shown) steps, \(Int(Date.now.timeIntervalSince(started))) s")
            if case .done = ending { return true }
        } catch {
            print("error: \(error.localizedDescription)")
        }
        return false
    }
}

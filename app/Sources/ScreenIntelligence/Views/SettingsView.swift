import AppKit
import Carbon
import SwiftUI

struct SettingsView: View {
    @Bindable var state: AppState
    var permissions: PermissionsManager

    @State private var apiKeyInput: String = ""
    @State private var keySavedNotice: String?
    @State private var isRecordingHotkey: Bool = false
    @State private var recorderMonitor: Any?

    var body: some View {
        Form {
            Section("Model & API Key") {
                Picker("Provider", selection: $state.provider) {
                    ForEach(ModelProviderKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }

                if state.provider == .signedInCLI {
                    Picker("Account / CLI", selection: $state.modelName) {
                        Text("gem (Gemini 4 Hydrogen, Google AI Pro)").tag("gem")
                        Text("gemp (Gemini 4 Neon, Google AI Pro)").tag("gemp")
                        Text("claude (Claude Code, signed in)").tag("claude")
                        Text("codex (OpenAI Codex, signed in)").tag("codex")
                        Text("ollama:qwen3.5:4b (Local, free & private)").tag("ollama:qwen3.5:4b")
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Text("Uses your existing signed-in CLI on this Mac. No API key needed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    if state.provider == .openAICompatible {
                        TextField("Base URL", text: $state.customBaseURL, prompt: Text("http://localhost:11434/v1"))
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        TextField("Model", text: $state.modelName)
                            .textFieldStyle(.roundedBorder)
                        Menu("Presets") {
                            ForEach(state.provider.suggestedModels, id: \.self) { m in
                                Button(m) { state.modelName = m }
                            }
                        }
                        .frame(width: 90)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            SecureField("Paste API key (stored in macOS Keychain)", text: $apiKeyInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Save") {
                                state.saveAPIKey(apiKeyInput)
                                apiKeyInput = ""
                                keySavedNotice = state.keyLast4 != nil ? "Saved in Keychain (••••\(state.keyLast4!))" : "Key removed"
                            }
                            .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if state.keyLast4 != nil {
                                Button("Clear", role: .destructive) {
                                    state.clearAPIKey()
                                    keySavedNotice = "Removed from Keychain"
                                }
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: state.keyLast4 != nil ? "lock.fill" : "lock.open")
                                .font(.caption)
                                .foregroundStyle(state.keyLast4 != nil ? .green : .secondary)
                            if let notice = keySavedNotice {
                                Text(notice)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let last4 = state.keyLast4 {
                                Text("Key stored in Keychain: ••••\(last4) (never written to disk)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("No key saved for \(state.provider.displayName) yet.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("Shortcut & Safety") {
                HStack {
                    Text("Summon shortcut")
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(state.summonShortcut.keycaps, id: \.self) { cap in
                            Text(cap)
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
                        }
                    }
                    Button(isRecordingHotkey ? "Press keys…" : "Change") {
                        toggleHotkeyRecorder()
                    }
                    Button("Reset") {
                        stopHotkeyRecorder()
                        state.summonShortcut = .defaultSummon
                    }
                }

                Stepper("Max steps per run: \(state.maxSteps)", value: $state.maxSteps, in: 3...50)

                Text("Escape cancels any active run immediately from anywhere on your Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("macOS Permissions") {
                permissionRow(
                    title: "Screen Recording",
                    granted: permissions.hasScreenRecording,
                    actionTitle: "Open Settings"
                ) {
                    permissions.requestScreenRecording()
                }

                permissionRow(
                    title: "Accessibility",
                    granted: permissions.hasAccessibility,
                    actionTitle: "Open Settings"
                ) {
                    permissions.requestAccessibility()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 470)
        .onAppear {
            permissions.startPolling()
        }
        .onDisappear {
            permissions.stopPolling()
            stopHotkeyRecorder()
        }
    }

    private func permissionRow(title: String, granted: Bool, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
            Text(title)
            Spacer()
            Text(granted ? "Granted" : "Required")
                .font(.caption)
                .foregroundStyle(granted ? .green : .secondary)
            if !granted {
                Button(actionTitle, action: action)
            }
        }
    }

    private func toggleHotkeyRecorder() {
        if isRecordingHotkey {
            stopHotkeyRecorder()
            return
        }
        isRecordingHotkey = true
        recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopHotkeyRecorder()
                return nil
            }
            let mods = HotkeyShortcut.carbonModifiers(from: event.modifierFlags)
            guard mods != 0 else { return nil }
            state.summonShortcut = HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: mods)
            stopHotkeyRecorder()
            return nil
        }
    }

    private func stopHotkeyRecorder() {
        isRecordingHotkey = false
        if let monitor = recorderMonitor {
            NSEvent.removeMonitor(monitor)
            recorderMonitor = nil
        }
    }
}

import AppKit
import Carbon
import SwiftUI

struct SettingsView: View {
    @Bindable var state: AppState
    var permissions: PermissionsManager
    @State private var key = ""
    @State private var savedKey: String?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Form {
            Section {
                permission("Screen Recording", permissions.screenRecording, "To see the app you're using.", permissions.requestScreenRecording)
                permission("Accessibility", permissions.accessibility, "To click and type. On macOS 27, press + in the list and pick Screen Intelligence.",
                           permissions.requestAccessibility)
            } header: {
                Text("Permissions")
            }

            Section {
                Picker("Use", selection: $state.provider) {
                    ForEach(ModelProvider.allCases) { Text($0.name).tag($0) }
                }
                if state.provider == .openAICompatible {
                    TextField("Address", text: $state.baseURL, prompt: Text("http://localhost:11434/v1"))
                    TextField("Model", text: $state.model)
                } else {
                    Picker("Model", selection: $state.model) {
                        ForEach(state.provider.models, id: \.self) { Text(ModelProvider.label(for: $0)).tag($0) }
                        if !state.provider.models.contains(state.model) { Text(state.model).tag(state.model) }
                    }
                }
                if state.provider.needsKey { keyRow }
            } header: {
                Text("Model")
            } footer: {
                Text("The model gets your request and a picture of the app you're using, not the rest of the screen. Finding what to click uses Jev, which sees the whole screen.")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Shortcut") {
                    Text(state.shortcut.keycaps.joined(separator: " ")).foregroundStyle(.secondary)
                    Button(recording ? "Press Keys…" : "Change") { toggleHotkeyRecorder() }
                }
                Stepper("Stop after \(state.maxSteps) steps", value: $state.maxSteps, in: 5...100, step: 5)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .task { await permissions.watch() }
        .task(id: state.provider) { savedKey = KeychainStore.last4(for: state.provider.keychainAccount) }
        .onDisappear { stopHotkeyRecorder() }
    }

    private func permission(_ name: String, _ on: Bool, _ why: String, _ ask: @escaping () -> Void) -> some View {
        LabeledContent {
            if on {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("On")
            } else {
                Button("Turn On…", action: ask)
            }
        } label: {
            Text(name)
            if !on { Text(why) }
        }
    }

    private var keyRow: some View {
        HStack {
            SecureField("Key", text: $key, prompt: Text(savedKey.map { "Saved, ends in \($0)" } ?? "Paste it here"))
            Button("Save") {
                _ = KeychainStore.save(key: key, for: state.provider.keychainAccount)
                key = ""
                savedKey = KeychainStore.last4(for: state.provider.keychainAccount)
            }
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if savedKey != nil {
                Button("Remove") {
                    KeychainStore.delete(for: state.provider.keychainAccount)
                    savedKey = nil
                }
            }
        }
    }

    private func toggleHotkeyRecorder() {
        if recording {
            stopHotkeyRecorder()
            return
        }
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopHotkeyRecorder()
                return nil
            }
            let mods = HotkeyShortcut.carbonModifiers(from: event.modifierFlags)
            guard mods & ~UInt32(shiftKey) != 0 else { return nil }  // shift alone would swallow normal typing
            state.shortcut = HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: mods)
            stopHotkeyRecorder()
            return nil
        }
    }

    private func stopHotkeyRecorder() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

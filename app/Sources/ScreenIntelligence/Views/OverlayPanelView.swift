import AppKit
import SwiftUI

struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

struct OverlayPanelView: View {
    @Bindable var state: AppState
    var onSubmit: () -> Void
    @FocusState private var isPromptFocused: Bool

    private let panelWidth: CGFloat = 440
    private let purpleAccent = Color(red: 124/255, green: 92/255, blue: 255/255) // #7c5cff
    private let glassTint = Color(red: 24/255, green: 16/255, blue: 48/255).opacity(0.56)

    private var canSend: Bool {
        !state.isRunActive
    }

    var body: some View {
        VStack(spacing: 0) {
            // Main compact 440pt frosted-glass command panel
            VStack(spacing: 0) {
                titleBar
                promptBox
                hintBar
            }
            .frame(width: panelWidth)
            .background(
                ZStack {
                    VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                    glassTint
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.20), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.38), radius: 22, x: 0, y: 12)
            .zIndex(2)

            // Tucked 416pt step tray that slides out once planning starts
            if state.showTray {
                StepTrayView(state: state, onReplay: onSubmit)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.onPanelHeight?($0) }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.25), value: state.showTray)
        .preferredColorScheme(.dark)
        .onAppear {
            isPromptFocused = true
        }
    }

    private var titleBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    trafficDot(Color(red: 1.0, green: 0.373, blue: 0.341)) {
                        state.onHidePanel?()
                    }
                    trafficDot(Color(red: 0.996, green: 0.737, blue: 0.180)) {
                        state.resetRun()
                    }
                    trafficDot(Color(red: 0.157, green: 0.784, blue: 0.251)) {
                        state.onOpenSettings?()
                    }
                }

                HStack(spacing: 4) {
                    Text("desk")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                    Text("· Screen Intelligence")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button {
                    state.onOpenSettings?()
                } label: {
                    HStack(spacing: 4) {
                        if !state.provider.requiresAPIKey {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Signed in")
                        } else {
                            Image(systemName: "key")
                                .font(.system(size: 9.5, weight: .semibold))
                            if let last4 = state.keyLast4 {
                                Text("Your key ••••\(last4)")
                            } else {
                                Text("Add key")
                            }
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    state.onOpenSettings?()
                } label: {
                    Text(state.shortModelLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
    }

    private func trafficDot(_ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 11, height: 11)
        }
        .buttonStyle(.plain)
    }

    private var promptBox: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(
                "",
                text: $state.promptText,
                prompt: Text("Tell it what to do on your screen…")
                    .foregroundStyle(.white.opacity(0.48)),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1...4)
            .frame(minHeight: 36, alignment: .topLeading)
            .focused($isPromptFocused)
            .disabled(state.isRunActive)
            .onSubmit {
                if canSend {
                    onSubmit()
                }
            }

            Button {
                if state.isRunActive {
                    state.stopRun()
                } else {
                    onSubmit()
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(sendButtonFill)
                        .frame(width: 30, height: 30)
                    Image(systemName: state.isRunActive ? "stop.fill" : "arrow.up")
                        .font(.system(size: state.isRunActive ? 11 : 13, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .help(state.isRunActive ? "Stop (Esc)" : "Run")
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(.black.opacity(0.24))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                )
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var sendButtonFill: Color {
        if state.isRunActive {
            return Color(red: 251/255, green: 191/255, blue: 36/255).opacity(0.85)
        }
        let hasText = !state.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasText ? purpleAccent : purpleAccent.opacity(0.55)
    }

    private var hintBar: some View {
        HStack {
            if state.isRunActive {
                HStack(spacing: 6) {
                    Button {
                        state.stopRun()
                    } label: {
                        Text("esc")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color(red: 251/255, green: 191/255, blue: 36/255).opacity(0.22))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color(red: 251/255, green: 191/255, blue: 36/255).opacity(0.75), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    Text("to stop")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                }

                Spacer()

                Text("Stops all clicking and typing")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
            } else {
                HStack(spacing: 4) {
                    ForEach(state.summonShortcut.keycaps, id: \.self) { cap in
                        keycap(cap)
                    }
                    Text("to summon")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.leading, 3)
                }

                Spacer()

                Button {
                    state.onOpenSettings?()
                } label: {
                    Text("Change it in Settings")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .frame(height: 28)
    }

    private func keycap(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.white.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(.white.opacity(0.28), lineWidth: 1)
            )
    }
}

import SwiftUI

/// One bar, like Spotlight. A line appears under it while it works, and the steps are there if you open them.
struct PanelView: View {
    static let width: CGFloat = 520
    @Bindable var state: AppState
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            bar
            if state.phase != .idle {
                Divider().padding(.horizontal, 16)
                status
                if state.showSteps && !state.steps.isEmpty { stepList }
            }
        }
        .frame(width: Self.width)
        .background(PanelBackground())
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.onPanelHeight?($0) }
        .frame(maxHeight: .infinity, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: .panelShown)) { _ in typing = true }
    }

    private var bar: some View {
        HStack(alignment: .center, spacing: 12) {
            TextField("What should I do?", text: $state.request, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 19))
                .lineLimit(1...5)
                .focused($typing)
                .disabled(state.isRunning)
                .onSubmit(state.start)
            Button {
                state.isRunning ? state.stop() : state.start()
            } label: {
                Image(systemName: state.isRunning ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 24))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(state.isRunning || state.hasRequest ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .disabled(!state.isRunning && !state.hasRequest)
            .accessibilityLabel(state.isRunning ? "Stop" : "Start")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            statusIcon.frame(width: 16)
            Text(state.message)
                .lineLimit(state.isRunning ? 2 : 12)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if state.phase == .confirming {
                Button("Don't") { state.confirm(false) }
                Button("Do It") { state.confirm(true) }.buttonStyle(.borderedProminent)
            } else if state.isRunning {
                Text("esc to stop").font(.callout).foregroundStyle(.secondary)
            } else if !state.steps.isEmpty {
                Button(state.showSteps ? "Hide Steps" : "Show Steps") { state.showSteps.toggle() }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var statusIcon: some View {
        switch state.phase {
        case .idle: EmptyView()
        case .thinking, .acting: ProgressView().controlSize(.small)
        case .confirming: Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .stopped: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
    }

    private var stepList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(state.steps) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: step.status == .done ? "checkmark" : step.status == .failed ? "xmark" : "ellipsis")
                            .font(.caption.bold())
                            .foregroundStyle(step.status == .failed ? .orange : .secondary)
                            .frame(width: 16)
                        Text(step.note.isEmpty ? step.label : "\(step.label): \(step.note)")
                            .lineLimit(3)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(CGFloat(state.steps.count) * 23 + 14, 240))
    }
}

/// The same frosted material system menus and Spotlight use, light or dark with the Mac.
private struct PanelBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.state = .active
        view.maskImage = {
            let r: CGFloat = 20
            let image = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) {
                NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill()
                return true
            }
            image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
            image.resizingMode = .stretch
            return image
        }()
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension Notification.Name {
    static let panelShown = Notification.Name("si.panelShown")
}

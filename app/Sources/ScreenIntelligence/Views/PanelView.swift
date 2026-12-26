import SwiftUI

/// One bar, like Spotlight. A line appears under it while it works, and the steps are there if you open them.
struct PanelView: View {
    static let width: CGFloat = 520
    static let margin: CGFloat = 36  // empty room around the glass for its shadow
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
        .modifier(Glassy())
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.onPanelHeight?($0) }
        .padding(Self.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { typing = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
            if $0.object is FloatingPanel { focusBox() }
        }
        .onChange(of: state.isRunning) { if !state.isRunning { focusBox() } }  // the box is off during a run, which drops the cursor
    }

    private func focusBox() {
        typing = false  // setting true again while it's already true does nothing
        DispatchQueue.main.async { typing = true }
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
                Button { state.confirm(false) } label: { Text("Don't  \(Text("N").foregroundStyle(.secondary))") }
                Button { state.confirm(true) } label: { Text("Do It  \(Text("Y").foregroundStyle(.secondary))") }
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

/// Liquid Glass, or the frosted look on Macs from before it.
private struct Glassy: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.clipShape(.rect(cornerRadius: 26, style: .continuous))  // the steps list has square corners
                .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.45)), in: .rect(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.primary.opacity(0.16)))  // glass vanishes on a white page
        } else {
            content.background(PanelBackground())
        }
    }
}

/// The same frosted material system menus use, light or dark with the Mac.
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

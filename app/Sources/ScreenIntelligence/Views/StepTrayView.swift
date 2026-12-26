import SwiftUI

struct StepTrayView: View {
    var state: AppState
    var onReplay: () -> Void

    private let trayWidth: CGFloat = 416
    private let trayTint = Color(red: 24/255, green: 16/255, blue: 48/255).opacity(0.44)
    private let greenFill = Color(red: 74/255, green: 222/255, blue: 128/255)   // #4ade80
    private let greenBadge = Color(red: 34/255, green: 197/255, blue: 94/255)   // #22c55e
    private let purpleSpin = Color(red: 167/255, green: 139/255, blue: 250/255) // #a78bfa
    private let amberColor = Color(red: 251/255, green: 191/255, blue: 36/255)  // #fbbf24

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: phase + "X of N done"
            HStack {
                Text(state.phaseTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text("\(state.doneCount) of \(state.steps.count) done")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white.opacity(0.14))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(state.phase == .stopped ? amberColor : greenFill)
                        .frame(width: geo.size.width * state.progressFraction)
                        .animation(.easeOut(duration: 0.35), value: state.progressFraction)
                }
            }
            .frame(height: 3)

            // Steps list
            VStack(spacing: 2) {
                ForEach(Array(state.steps.prefix(state.visibleStepCount).enumerated()), id: \.element.id) { _, step in
                    stepRow(step)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                }
            }
            .animation(.easeOut(duration: 0.25), value: state.visibleStepCount)

            Divider()
                .overlay(.white.opacity(0.12))
                .padding(.top, 2)

            // Action footer + Replay button
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    if state.phase == .done {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(greenBadge)
                    } else if state.phase == .stopped {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(amberColor)
                    }
                    Text(state.actionLead)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                    Text(state.actionText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)

                if case .awaitingConfirmation = state.phase {
                    Button("Don't") { state.answerConfirmation(false) }
                        .buttonStyle(.bordered)
                    Button("Do it") { state.answerConfirmation(true) }
                        .buttonStyle(.borderedProminent)
                        .tint(amberColor)
                }

                if state.phase == .done || state.phase == .stopped {
                    Button {
                        onReplay()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Replay")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.white.opacity(0.12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(.white.opacity(0.20), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: trayWidth)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                trayTint
            }
        )
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 4,
                bottomLeadingRadius: 14,
                bottomTrailingRadius: 14,
                topTrailingRadius: 4,
                style: .continuous
            )
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 4,
                bottomLeadingRadius: 14,
                bottomTrailingRadius: 14,
                topTrailingRadius: 4,
                style: .continuous
            )
            .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.30), radius: 16, x: 0, y: 10)
    }

    private func stepRow(_ step: PlanStep) -> some View {
        HStack(spacing: 9) {
            stepBadge(step)
                .frame(width: 18, height: 18)

            Text(step.label)
                .font(.system(size: 13))
                .foregroundStyle(step.status == .done ? .white.opacity(0.70) : .white)
                .lineLimit(2)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(step.status == .active ? purpleSpin.opacity(0.18) : .clear)
        )
        .animation(.easeOut(duration: 0.2), value: step.status)
    }

    @ViewBuilder
    private func stepBadge(_ step: PlanStep) -> some View {
        switch step.status {
        case .done:
            ZStack {
                Circle().fill(greenBadge)
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 17, height: 17)
        case .active:
            StepSpinner(color: purpleSpin)
                .frame(width: 17, height: 17)
        case .stopped:
            ZStack {
                Circle().fill(amberColor.opacity(0.22))
                Circle().strokeBorder(amberColor, lineWidth: 1.4)
                Image(systemName: "stop.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(amberColor)
            }
            .frame(width: 17, height: 17)
        case .pending:
            ZStack {
                Circle()
                    .strokeBorder(.white.opacity(0.45), lineWidth: 1.4)
                Text("\(step.index)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .frame(width: 17, height: 17)
        }
    }
}

private struct StepSpinner: View {
    let color: Color
    @State private var angle: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.25), lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(angle))
        }
        .onAppear {
            withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                angle = 360
            }
        }
    }
}

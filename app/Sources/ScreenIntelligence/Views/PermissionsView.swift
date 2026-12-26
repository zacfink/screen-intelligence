import SwiftUI

struct PermissionsView: View {
    var permissions: PermissionsManager
    var onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color(red: 124/255, green: 92/255, blue: 255/255))
                    Text("Screen Intelligence Permissions")
                        .font(.title2.bold())
                }
                Text("Screen Intelligence needs two macOS permissions to see what is on your screen and carry out steps safely. Nothing runs unless you ask, and Escape stops everything immediately.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                permissionCard(
                    icon: "rectangle.dashed.badge.record",
                    title: "Screen Recording",
                    detail: "Captures a screenshot when you submit a request so your chosen model can plan the steps. Our own overlay is excluded.",
                    granted: permissions.hasScreenRecording,
                    buttonLabel: "Grant Screen Recording"
                ) {
                    permissions.requestScreenRecording()
                }

                permissionCard(
                    icon: "hand.point.up.left",
                    title: "Accessibility",
                    detail: "Lets Screen Intelligence find UI elements, detect password fields (so it never types into them), and perform clicks and typing.",
                    granted: permissions.hasAccessibility,
                    buttonLabel: "Grant Accessibility"
                ) {
                    permissions.requestAccessibility()
                }
            }

            HStack {
                Button("Check Again") {
                    permissions.refresh()
                }
                Spacer()
                Button(permissions.allGranted ? "Continue" : "Continue in Demo Mode") {
                    onContinue()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 470)
        .onAppear {
            permissions.startPolling()
        }
        .onDisappear {
            permissions.stopPolling()
        }
    }

    private func permissionCard(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        buttonLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(granted ? .green : Color(red: 124/255, green: 92/255, blue: 255/255))
                .frame(width: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer()
                    Label(granted ? "Enabled" : "Not granted", systemImage: granted ? "checkmark.circle.fill" : "circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(granted ? .green : .secondary)
                }

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !granted {
                    Button(buttonLabel, action: action)
                        .controlSize(.small)
                        .padding(.top, 4)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        )
    }
}

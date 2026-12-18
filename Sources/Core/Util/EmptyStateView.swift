import SwiftUI

/// Reusable empty-state placeholder: tinted icon medallion, title,
/// optional subtitle and optional capsule action button. Used across
/// mail lists and management screens so empty screens look consistent.
struct EmptyStateView: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var actionSystemImage: String = "arrow.clockwise"
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            MailEmblem(symbol: icon, size: 72)
                .padding(.bottom, 8)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let action, let actionTitle {
                Button {
                    Haptics.light()
                    action()
                } label: {
                    Label(actionTitle, systemImage: actionSystemImage)
                        .font(.subheadline.weight(.semibold))
                }
                .mailPrimaryButton()
                .controlSize(.large)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

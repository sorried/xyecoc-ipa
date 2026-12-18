import SwiftUI

/// Строка письма в списке. Плотность и превью настраиваются
/// («list_density», «row_preview»); значения читаются напрямую —
/// настройка применяется при следующей перерисовке списка.
struct MailRowView: View {
    let state: MailRowState

    private var density: ListDensity { Prefs.listDensity }
    private var preview: RowPreview { Prefs.rowPreview }

    private var avatarSize: CGFloat {
        switch density {
        case .compact: return 36
        case .regular: return 46
        case .spacious: return 52
        }
    }

    private var verticalPadding: CGFloat {
        switch density {
        case .compact: return 0
        case .regular: return 6
        case .spacious: return 8
        }
    }

    private var lineSpacing: CGFloat {
        switch density {
        case .compact: return 2
        case .regular: return 4
        case .spacious: return 5
        }
    }

    private var titleFont: Font {
        density == .compact ? .subheadline : .body
    }

    private var subjectFont: Font {
        density == .compact ? .footnote : .subheadline
    }

    private var snippetFont: Font {
        density == .compact ? .caption : .footnote
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(email: state.email, displayName: state.sender, size: avatarSize)
                .opacity(state.isRead ? 0.76 : 1.0)
                .overlay(alignment: .topTrailing) {
                    if !state.isRead {
                        Circle()
                            .fill(.tint)
                            .frame(width: 11, height: 11)
                            .overlay { Circle().stroke(Color(.systemBackground), lineWidth: 2) }
                    }
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: lineSpacing) {
                HStack(spacing: 5) {
                    Text(state.sender)
                        .font(titleFont)
                        .fontWeight(state.isRead ? .medium : .bold)
                        .accessibilityValue(state.isRead ? "" : "Непрочитанное")
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    Text(state.formattedDate)
                        .font(.caption.monospacedDigit())
                        .lineLimit(1)
                        .layoutPriority(1)
                        .foregroundStyle(.secondary)

                    if state.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 6) {
                    Text(state.subject)
                        .font(subjectFont)
                        .fontWeight(state.isRead ? .regular : .semibold)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if state.hasAttachments {
                        Image(systemName: "paperclip")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Есть вложения")
                    }
                    if state.isImportant {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Важное")
                    }
                }

                if preview != .hidden && !state.snippet.isEmpty {
                    Text(state.snippet)
                        .font(snippetFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(preview == .oneLine ? 1 : 2)
                }

                if let tag = state.tagName, !tag.isEmpty {
                    TagBadge(name: tag, colorHex: state.tagColorHex)
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .alignmentGuide(.listRowSeparatorLeading) { _ in avatarSize + 12 }
    }
}

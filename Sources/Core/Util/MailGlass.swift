import SwiftUI

extension View {
    func mailPanel(radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(.regularMaterial, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.48), .primary.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.8
                )
                .allowsHitTesting(false)
            }
    }

    @ViewBuilder
    func mailControlBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        } else {
            mailPanel(radius: 26)
        }
        #else
        mailPanel(radius: 26)
        #endif
    }

    @ViewBuilder
    func mailPrimaryButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent).buttonBorderShape(.capsule)
        } else {
            buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
        #else
        buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        #endif
    }
}

/// Shared emblem for sign-in, lock and empty states.
struct MailEmblem: View {
    let symbol: String
    var size: CGFloat = 84
    @AppStorage("app_theme") private var theme: AppTheme = .cyan

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                shape.fill(LinearGradient(
                    colors: [theme.color, theme.color.opacity(0.82), .indigo.opacity(0.76)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .background(.black.opacity(0.22), in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.8), .clear, .white.opacity(0.32)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1
                    )
                }
                .shadow(color: theme.color.opacity(0.24), radius: 14, y: 7)
            }
            .accessibilityHidden(true)
    }
}

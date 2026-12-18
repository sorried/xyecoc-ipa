import SwiftUI

/// The same contour is used for the coloured silk and its hairline edge.
private struct Tide: Shape {
    let depth: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, d = depth
        var p = Path()
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: 0, y: h * (0.32 + d * 0.62)))
        p.addCurve(to: CGPoint(x: w, y: h * (0.48 - d * 0.34)),
                   control1: CGPoint(x: w * 0.42, y: h * (1.34 - d * 0.75)),
                   control2: CGPoint(x: w * 0.63, y: h * (0.06 + d * 0.45)))
        p.addLine(to: CGPoint(x: w, y: 0))
        p.closeSubpath()
        return p
    }
}

struct MailBackdrop: View {
    @AppStorage("app_theme") private var theme: AppTheme = .cyan
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var intensity: Double = 0.14

    var body: some View {
        let dark = scheme == .dark
        let paper = dark ? Color(red: 0.042, green: 0.061, blue: 0.085)
                         : Color(red: 0.954, green: 0.966, blue: 0.978)
        ZStack(alignment: .top) {
            paper
            if !opaque {
                EllipticalGradient(colors: [theme.color.opacity(intensity), .clear],
                                   center: .topTrailing, endRadiusFraction: 0.82)
                GeometryReader { space in
                    ZStack {
                        ForEach(0..<4, id: \.self) { i in
                            let fold = Tide(depth: CGFloat(i) / 3)
                            fold.fill(LinearGradient(
                                colors: [.indigo.opacity(0.55), theme.color, .clear],
                                startPoint: .bottomLeading, endPoint: .topTrailing
                            ))
                            .overlay {
                                fold.stroke(.white.opacity(dark ? 0.54 : 0.92), lineWidth: 1)
                            }
                            .opacity(intensity * (i == 3 ? 0.92 : 0.48))
                        }
                    }
                    .frame(height: space.size.height * (intensity > 0.3 ? 0.76 : 0.45))
                    .mask(LinearGradient(colors: [.clear, .white, .white, .clear],
                                         startPoint: .top, endPoint: .bottom))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Folded stationery drawn in local coordinates so edges stay sharp at any scale.
struct EnvelopeMark: View {
    @AppStorage("app_theme") private var theme: AppTheme = .cyan
    var width: CGFloat = 110

    var body: some View {
        let shell = RoundedRectangle(cornerRadius: width * 0.16, style: .continuous)
        ZStack {
            shell.fill(theme.color.gradient)
                .rotationEffect(.degrees(-14))
                .offset(x: -width * 0.045, y: -width * 0.095)
            shell.fill(LinearGradient(colors: [.white, theme.color.opacity(0.9), .indigo],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h))
                    p.addLine(to: CGPoint(x: w / 2, y: h * 0.34))
                    p.addLine(to: CGPoint(x: w, y: h))
                }
                .fill(.white.opacity(0.38))
                Path { p in
                    p.move(to: .zero)
                    p.addLine(to: CGPoint(x: 0, y: h * 0.10))
                    p.addLine(to: CGPoint(x: w * 0.42, y: h * 0.56))
                    p.addQuadCurve(to: CGPoint(x: w * 0.58, y: h * 0.56),
                                   control: CGPoint(x: w / 2, y: h * 0.65))
                    p.addLine(to: CGPoint(x: w, y: h * 0.10))
                    p.addLine(to: CGPoint(x: w, y: 0))
                }
                .fill(LinearGradient(colors: [.white, .white.opacity(0.76)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.22), radius: 5, y: 4)
            }
            .clipShape(shell)
            shell.strokeBorder(.white.opacity(0.6), lineWidth: 1)
        }
        .frame(width: width, height: width * 0.72)
        .rotationEffect(.degrees(6))
        .shadow(color: theme.color.opacity(0.30), radius: 22, y: 14)
        .accessibilityHidden(true)
    }
}

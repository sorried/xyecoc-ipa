import SwiftUI
import CryptoKit

struct AvatarView: View {
    let email: String
    let displayName: String
    let size: CGFloat

    init(email: String, displayName: String = "", size: CGFloat = 40) {
        self.email = email
        self.displayName = displayName
        self.size = size
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(deterministicGradient(for: email.isEmpty ? displayName : email))
                .frame(width: size, height: size)
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.52), .clear, .black.opacity(0.10)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1
                    )
                }

            Text(extractInitials())
                .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(width: size, height: size)
    }

    private func extractInitials() -> String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            let parts = name.split { $0.isWhitespace || $0 == "." || $0 == "_" }
                .map(String.init)
                .filter { !$0.isEmpty }

            if parts.count >= 2,
               let first = parts[0].first,
               let second = parts[1].first {
                return "\(first)\(second)".uppercased()
            } else if let singleWord = parts.first {
                let cleanWord = singleWord.filter { $0.isLetter || $0.isNumber }
                if cleanWord.count >= 2 {
                    return String(cleanWord.prefix(2)).uppercased()
                } else if let firstChar = cleanWord.first {
                    return String(firstChar).uppercased()
                }
            }
        }

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanEmail.isEmpty {
            let userPart = cleanEmail.split(separator: "@").first.map(String.init) ?? cleanEmail
            let components = userPart.split { character in
                character == "." || character == "_" || character == "-" || character.isWhitespace
            }.map(String.init).filter { !$0.isEmpty }

            if components.count >= 2,
               let firstChar = components[0].first,
               let secondChar = components[1].first {
                return "\(firstChar)\(secondChar)".uppercased()
            }

            if let singleWord = components.first {
                let lettersOnly = singleWord.filter { $0.isLetter || $0.isNumber }
                if lettersOnly.count >= 2 {
                    return String(lettersOnly.prefix(2)).uppercased()
                }
                if let firstChar = lettersOnly.first {
                    return String(firstChar).uppercased()
                }
            }
        }

        return "?"
    }

    private func deterministicGradient(for input: String) -> LinearGradient {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digest = SHA256.hash(data: Data(normalized.utf8))
        // Nearby hues keep the middle of the gradient saturated.
        let hues: [Double] = [0.47, 0.54, 0.59, 0.64, 0.72, 0.91, 0.045, 0.40]
        let hue = hues[Int(Array(digest).first ?? 0) % hues.count]
        return LinearGradient(
            colors: [Color(hue: hue, saturation: 0.53, brightness: 0.80),
                     Color(hue: hue + 0.048, saturation: 0.76, brightness: 0.49)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

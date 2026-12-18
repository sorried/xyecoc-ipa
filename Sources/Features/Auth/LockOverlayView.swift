import SwiftUI

struct LockOverlayView: View {
    @ObservedObject var security = SecurityManager.shared
    var onEmergencyReset: () async -> Bool
    @State private var resetting = false
    @State private var resetFailed = false

    @State private var enteredPin: String = ""
    @State private var shakeOffset: CGFloat = 0
    @State private var showResetAlert: Bool = false

    private let columns: [GridItem] = [
        GridItem(.fixed(76), spacing: 24),
        GridItem(.fixed(76), spacing: 24),
        GridItem(.fixed(76), spacing: 24)
    ]

    var body: some View {
        ZStack {
            MailBackdrop(intensity: 0.36)
            GeometryReader { proxy in
                ScrollView(showsIndicators: false) {
                    keypad
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
            }
        }
        .disabled(resetting)
        .task {
            security.refreshLockout()
            if security.isBiometricsAvailable && !security.isInLockout {
                _ = await security.authenticateWithBiometrics()
            }
        }
        .alert("Сброс PIN-кода", isPresented: $showResetAlert) {
            Button("Отмена", role: .cancel) { }
            Button("Сбросить и выйти", role: .destructive) {
                resetting = true
                Task {
                    let signedOut = await onEmergencyReset()
                    resetFailed = !signedOut || !security.removePin()
                    resetting = false
                }
            }
        } message: {
            Text("Вы выйдете из всех ящиков на этом устройстве. Локальный кэш будет очищен. Для каждого ящика потребуется войти заново.")
        }
        .alert("Не удалось сбросить PIN-код", isPresented: $resetFailed) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text("Блокировка осталась включённой. Попробуйте ещё раз.")
        }
    }

    private var keypad: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)

            VStack(spacing: 12) {
                MailEmblem(symbol: "lock.shield.fill", size: 68)

                Text("Введите PIN-код")
                    .font(.title2.bold())

                Text(security.isInLockout
                     ? "Слишком много попыток. Повтор через \(security.lockoutRemaining) с"
                     : "Для доступа к почте")
                    .font(.footnote)
                    .foregroundStyle(security.isInLockout ? .red : .secondary)
            }

            Spacer(minLength: 20)

            // PIN indicator dots
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .fill(index < enteredPin.count ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(width: 16, height: 16)
                        .scaleEffect(index < enteredPin.count ? 1.15 : 1.0)
                        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: enteredPin.count)
                }
            }
            .padding(.vertical, 12)
            .offset(x: shakeOffset)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Введено цифр: \(enteredPin.count) из 4")

            Spacer(minLength: 24)

            // Keypad grid
            VStack(spacing: 16) {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(1...9, id: \.self) { digit in
                        KeypadButton(title: "\(digit)", systemImage: nil) {
                            handleDigit("\(digit)")
                        }
                    }

                    // Bottom row
                    if security.isBiometricsAvailable {
                        KeypadButton(title: nil, systemImage: security.biometricIconName) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Task {
                                _ = await security.authenticateWithBiometrics()
                            }
                        }
                    } else {
                        Color.clear
                            .frame(width: 76, height: 76)
                    }

                    KeypadButton(title: "0", systemImage: nil) {
                        handleDigit("0")
                    }

                    KeypadButton(title: nil, systemImage: "delete.left.fill") {
                        handleBackspace()
                    }
                }
            }
            .opacity(security.isInLockout ? 0.35 : 1)
            .disabled(security.isInLockout)
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                security.refreshLockout()
            }

            Spacer(minLength: 28)

            Button("Забыли PIN-код?") {
                showResetAlert = true
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 16)
    }

    private func handleDigit(_ digit: String) {
        guard !security.isInLockout else { return }
        guard enteredPin.count < 4 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        enteredPin.append(digit)
        if enteredPin.count == 4 {
            validatePin()
        }
    }

    private func handleBackspace() {
        guard !enteredPin.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        enteredPin.removeLast()
    }

    private func validatePin() {
        if security.verifyPin(enteredPin) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            enteredPin = ""
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            withAnimation(.easeInOut(duration: 0.08).repeatCount(4, autoreverses: true)) {
                shakeOffset = 12
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                shakeOffset = 0
                enteredPin = ""
            }
        }
    }
}

private struct KeypadButton: View {
    let title: String?
    let systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.regularMaterial)
                    .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                    .frame(width: 76, height: 76)

                if let title = title {
                    Text(title)
                        .font(.system(size: 30, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.primary)
                } else if let systemImage = systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.primary)
                }
            }
        }
        .buttonStyle(KeypadButtonStyle())
    }
}

private struct KeypadButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.6 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
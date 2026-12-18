import SwiftUI

// MARK: - Auth state machine

enum AuthState: Equatable {
    case idle
    case loading
    case success
    case requires2FA(email: String, password: String)
    case error(String)
}

@MainActor
final class AuthViewModel: ObservableObject {
    @Published var state: AuthState = .idle
    @Published private(set) var verifying = false
    @Published private(set) var codeError: String?
    private let repo = AuthRepository()
    private var loginTask: Task<Void, Never>?

    var isLoading: Bool { state == .loading }

    func login(email: String, password: String) {
        guard !isLoading else { return }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = email.contains("@") ? email : "\(email)@xyecoc.com"
        state = .loading
        loginTask = Task {
            let resp = await repo.login(email: full, password: password)
            guard !Task.isCancelled else { return }
            loginTask = nil
            switch resp.status {
            case 1:
                state = .success
            case 2:
                state = .requires2FA(email: full, password: password)
            default:
                state = .error(resp.message ?? "Ошибка входа")
            }
        }
    }

    func cancelLogin() {
        guard isLoading else { return }
        loginTask?.cancel()
        loginTask = nil
        state = .idle
    }

    func verify2fa(code: String) {
        guard case let .requires2FA(email, password) = state, !verifying else { return }
        verifying = true
        codeError = nil
        Task {
            defer { verifying = false }
            let resp = await repo.verify2fa(email: email, password: password, code: code)
            if resp.isSuccess() {
                state = .success
            } else {
                codeError = resp.message ?? "Проверьте код и попробуйте ещё раз"
            }
        }
    }

    func reset() {
        guard !verifying else { return }
        codeError = nil
        state = .idle
    }
}

// MARK: - Root

/// Блюр-щит для переключателя задач: скрывает письма от чужих глаз,
/// пока сцена не активна (настройка «privacy_switcher»).
private struct PrivacyShieldOverlay: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .font(.largeTitle)
                Text("Содержимое скрыто")
                    .font(.headline)
            }
            .foregroundStyle(.secondary)
        }
        .ignoresSafeArea()
    }
}

struct ContentView: View {
    @StateObject private var accounts = AccountStore()
    @ObservedObject private var security = SecurityManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var enteredBackground = false

    @AppStorage("app_theme") private var selectedTheme: AppTheme = .cyan
    @AppStorage("app_language") private var selectedLanguage: AppLanguage = .ru
    @AppStorage("app_appearance") private var appearance: AppAppearance = .system

    var body: some View {
        ZStack {
            Group {
                if security.isLocked {
                    LockOverlayView {
                        await accounts.logoutAllForPinReset()
                    }
                } else if let active = accounts.activeEmail {
                    NavigationStack {
                        InboxView(accounts: accounts)
                    }
                    .id(active)
                } else {
                    LoginFlowView {
                        await accounts.onLoggedIn()
                    }
                }
            }
            .tint(selectedTheme.color)
            .preferredColorScheme(appearance.colorScheme)
            .environment(\EnvironmentValues.locale, Locale(identifier: selectedLanguage.rawValue))
            .task { await accounts.syncActiveCache() }
            .task {
                // Фоновая проверка писем: тихий аудиотрек, если включён.
                if Prefs.keepaliveEnabled {
                    SilentKeepAlive.shared.start()
                }
            }

            if !security.isLocked, scenePhase != .active, Prefs.privacySwitcher, accounts.activeEmail != nil {
                // Щит приватности: в переключателе задач и на уведомлениях
                // содержимое скрыто («privacy_switcher»).
                PrivacyShieldOverlay()
                    .transition(.opacity)
                    .zIndex(998)
            }
        }
        .onChange(of: scenePhase) { newPhase in
            // Блокировка срабатывает ТОЛЬКО при возврате из настоящего фона.
            // Системный диалог Face ID гоняет сцену active<->inactive —
            // реагировать на него нельзя, иначе Face ID зацикливается:
            // prompt -> разблокировка -> active -> снова лок -> prompt.
            switch newPhase {
            case .background:
                enteredBackground = true
                security.appDidEnterBackground()
            case .active:
                if enteredBackground {
                    enteredBackground = false
                    security.appDidBecomeActive()
                }
            default:
                break
            }
        }
        .animation(.easeInOut(duration: 0.15), value: scenePhase != .active)
    }
}

// MARK: - Login flow wrapper

struct LoginFlowView: View {
    var onAuthenticated: () async -> Void
    @StateObject private var vm = AuthViewModel()

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                Group {
                    switch vm.state {
                    case .requires2FA(let email, _):
                        TwoFactorView(vm: vm, email: email)
                    default:
                        LoginView(vm: vm)
                    }
                }
                .frame(maxWidth: 440)
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background { MailBackdrop(intensity: 0.62) }
        .onDisappear { vm.cancelLogin() }
        .onChange(of: vm.state) { newValue in
            if newValue == .success { Task { await onAuthenticated() } }
        }
    }
}

// MARK: - Login

struct LoginView: View {
    @ObservedObject var vm: AuthViewModel
    @State private var email = ""
    @State private var password = ""
    @FocusState private var focus: Field?
    private enum Field { case email, password }

    private var canSubmit: Bool {
        !vm.isLoading && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        vm.login(email: email, password: password)
    }

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 8) {
                EnvelopeMark()
                    .padding(.bottom, 20)
                Text("Xyecoc Mail")
                    .font(.largeTitle.weight(.bold))
                    .tracking(-0.9)
                Text("Вход в почту")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                inputField(systemImage: "at") {
                    TextField("Имя ящика или email", text: $email)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                Divider().padding(.leading, 46)
                inputField(systemImage: "lock") {
                    SecureField("Пароль", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }
            }
            .mailPanel(radius: 24)
            .disabled(vm.isLoading)

            if case .error(let message) = vm.state {
                Text(message).font(.footnote).foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }

            Button(action: submit) {
                if vm.isLoading {
                    ProgressView().tint(.white).frame(maxWidth: .infinity)
                } else {
                    Text("Войти")
                        .bold().frame(maxWidth: .infinity, minHeight: 26)
                }
            }
            .mailPrimaryButton()
            .controlSize(.large)
            .disabled(!canSubmit)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 30)
    }

    private func inputField<Content: View>(
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 22)
            content()
        }
        .padding(18)
    }
}

// MARK: - Two-Factor

struct TwoFactorView: View {
    @ObservedObject var vm: AuthViewModel
    let email: String
    @State private var code = ""

    var body: some View {
        VStack(spacing: 22) {
            MailEmblem(symbol: "lock.shield.fill", size: 72)
            Text("Подтверждение входа")
                .font(.title2.bold()).multilineTextAlignment(.center)
            Text("Введите 6-значный код из приложения-аутентификатора для \(email)")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            TextField("000000", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .disabled(vm.verifying)
                .multilineTextAlignment(.center)
                .font(.title.monospaced())
                .tracking(6)
                .padding()
                .mailPanel(radius: 24)
                .accessibilityLabel("Код подтверждения")
                .onChange(of: code) { newValue in
                    code = String(newValue.filter { $0.isASCII && $0.isNumber }.prefix(6))
                }

            if let message = vm.codeError {
                Text(message).font(.footnote).foregroundStyle(.red)
            }

            Button {
                vm.verify2fa(code: code)
            } label: {
                if vm.verifying {
                    ProgressView().tint(.white).frame(maxWidth: .infinity)
                } else {
                    Text("Подтвердить").bold().frame(maxWidth: .infinity)
                }
            }
            .mailPrimaryButton()
            .controlSize(.large)
            .disabled(vm.verifying || code.count < 6)

            Button("Назад") { vm.reset() }
                .disabled(vm.verifying)
                .font(.footnote)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 30)
    }
}

#Preview {
    ContentView()
}

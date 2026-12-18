//
//  ComposeView.swift
//  XyecocMail
//
//  Port of `ComposeScreen.kt` + `ComposeViewModel`. Compose / reply / forward
//  with a rich (HTML) body, signature auto-append, and native attachment
//  import via PhotosPicker and .fileImporter (base64-encoded to match
//  `MailRepository.sendMail`).
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Seed for reply / forward presentation

struct ComposeSeed: Identifiable {
    let id = UUID()
    var to: String = ""
    var subject: String = ""
    var body: String = ""
}

// MARK: - ViewModel

@MainActor
final class ComposeViewModel: ObservableObject {

    @Published var isSending = false
    @Published var isAutoSaving = false
    @Published var signature = ""
    @Published var signatureForReply = true
    @Published var signatureForNew = true
    @Published var aliases: [AliasAddress] = []

    private let mailRepo = MailRepository()
    private let settingsRepo = SettingsRepository()

    func load() async {
        let profile = await settingsRepo.getProfile()
        if let sig = profile.signature, !sig.isEmpty { signature = sig }
        signatureForReply = profile.signatureReply ?? true
        signatureForNew = profile.signatureNew ?? true
        let addresses = await settingsRepo.fetchAddresses()
        if let list = addresses.addresses { aliases = list }
    }

    /// Returns nil on success, or a localized error message on failure.
    /// Автосохранение черновика идёт под isAutoSaving, чтобы не мигать
    /// спиннером на кнопке отправки каждые несколько секунд.
    func send(recipients: String,
              subject: String,
              body: String,
              attachments: [Attachment],
              isDraft: Bool,
              isReply: Bool = false,
              from: String? = nil,
              isAutosave: Bool = false) async -> String? {
        let users = recipients
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if users.isEmpty { return "Укажите получателя" }

        let useSignature = isReply ? signatureForReply : signatureForNew
        let fullBody: String
        if !isDraft && useSignature && !signature.isEmpty && !body.contains(signature) {
            fullBody = "\(body)<br><br>\(signature)"
        } else {
            fullBody = body
        }

        if isAutosave { isAutoSaving = true } else { isSending = true }
        let response = await mailRepo.sendMail(recipients: users,
                                               subject: subject,
                                               messageHtml: fullBody,
                                               attachments: attachments,
                                               isDraft: isDraft,
                                               from: from)
        if isAutosave { isAutoSaving = false } else { isSending = false }
        return response.isSuccess() ? nil : (response.message ?? "Ошибка при отправке письма")
    }
}

// MARK: - Screen

struct ComposeView: View {

    @StateObject private var vm = ComposeViewModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let replyMode: Bool

    @State private var to: String
    @State private var subject: String
    @State private var bodyText: String
    @State private var attachments: [Attachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var errorText: String?
    @State private var showSendDisabled = false
    @State private var showDraftAlert = false
    @State private var autoSaveTask: Task<Void, Never>?
    @State private var lastAutoSavedKey: String?
    @AppStorage("confirm_send") private var confirmSend = false
    @State private var showConfirmSend = false
    @State private var undoActive = false
    @State private var undoCountdown = 0
    @State private var undoTask: Task<Void, Never>?

    private let senderEmail = KeychainManager.shared.getEmail() ?? ""
    @State private var selectedSender: String
    private enum Field { case recipient, subject, body }
    @FocusState private var focus: Field?
    @State private var showFormatting = false

    private var hasContent: Bool {
        !to.isEmpty || !subject.isEmpty || !bodyText.isEmpty || !attachments.isEmpty
    }

    /// Отпечаток содержимого: autosave отправляет черновик на сервер,
    /// только когда он реально изменился с прошлой автосохранки.
    private var draftContentKey: String {
        [to, subject, bodyText, attachments.map(\.fileName).joined(separator: ",")]
            .joined(separator: "\u{1F}")
    }

    init(seed: ComposeSeed = ComposeSeed()) {
        _to = State(initialValue: seed.to)
        _subject = State(initialValue: seed.subject)
        _bodyText = State(initialValue: seed.body)
        _selectedSender = State(initialValue: KeychainManager.shared.getEmail() ?? "")
        replyMode = seed.subject.lowercased().hasPrefix("re:")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        senderPicker
                        Divider()
                        HStack(spacing: 12) {
                            fieldLabel("Кому")
                            TextField("Адреса через запятую", text: $to)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .recipient)
                                .submitLabel(.next)
                                .onSubmit { focus = .subject }
                        }
                        .frame(minHeight: 54)
                        Divider()
                        TextField("Тема письма", text: $subject)
                            .font(.title3.weight(.semibold))
                            .focused($focus, equals: .subject)
                            .submitLabel(.next)
                            .onSubmit { focus = .body }
                            .frame(minHeight: 60)
                        bodyEditor
                        if !vm.signature.isEmpty && (replyMode ? vm.signatureForReply : vm.signatureForNew) {
                            signaturePreview
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                    .mailPanel(radius: 26)
                    if !attachments.isEmpty { attachmentList }
                }
                .padding(14)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if !undoActive { editingTools }
            }
            .background { MailBackdrop(intensity: 0.26) }
            .navigationTitle(replyMode ? "Ответ на письмо" : "Новое письмо")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .task { await vm.load() }
            .fileImporter(isPresented: $showFileImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true,
                          onCompletion: handleFileImport)
            .onChange(of: photoItems) { _ in loadSelectedPhotos() }
            .alert("Не удалось", isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: { Text(errorText ?? "") }
        }
        .alert("Отправка писем временно недоступна ✉️", isPresented: $showSendDisabled) {
            Button("Запросить доступ") {
                if let url = URL(string: "https://t.me/m/0asmI6p2OWU0") { openURL(url) }
                showSendDisabled = false
            }
            Button("Понятно", role: .cancel) { showSendDisabled = false }
        } message: {
            Text("Для защиты сервиса от спама отправка по умолчанию отключена для новых аккаунтов. Свяжитесь с поддержкой, чтобы включить её.")
        }
        .alert("Сохранить черновик?", isPresented: $showDraftAlert) {
            Button("Сохранить") { Task { await saveDraft() } }
            Button("Удалить", role: .destructive) { dismiss() }
            Button("Отмена", role: .cancel) { startAutoSave() }
        } message: {
            Text("У вас есть несохранённые изменения.")
        }
        .confirmationDialog("Отправить письмо?", isPresented: $showConfirmSend, titleVisibility: .visible) {
            Button("Отправить") { Task { await beginSend() } }
            Button("Отмена", role: .cancel) { }
        } message: {
            Text("Получатели: \(to)")
        }
        .overlay(alignment: .bottom) {
            if undoActive {
                HStack(spacing: 10) {
                    Image(systemName: "paperplane.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Письмо будет отправлено через \(undoCountdown) с")
                        .font(.subheadline)
                    Spacer()
                    Button("Отменить") { cancelUndoSend() }
                        .font(.subheadline.weight(.semibold))
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: undoActive)
        .onAppear { startAutoSave() }
        .onDisappear {
            autoSaveTask?.cancel()
            undoTask?.cancel()
        }
    }

    private func startAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, hasContent, !vm.isSending, !vm.isAutoSaving else { continue }
                let key = draftContentKey
                guard key != lastAutoSavedKey else { continue }
                let error = await vm.send(recipients: to, subject: subject, body: bodyText,
                                          attachments: attachments, isDraft: true,
                                          isReply: replyMode, from: selectedSender,
                                          isAutosave: true)
                if error == nil {
                    lastAutoSavedKey = key
                }
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Отмена") {
                autoSaveTask?.cancel()
                if hasContent {
                    showDraftAlert = true
                } else {
                    dismiss()
                }
            }
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button {
                Task { await saveDraft() }
            } label: { Image(systemName: "tray.and.arrow.down") }
            .accessibilityLabel("Сохранить черновик")
            .disabled(vm.isSending || (to.isEmpty && subject.isEmpty && bodyText.isEmpty))
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            if vm.isSending {
                ProgressView()
            } else {
                Button {
                    Task { await sendMessage() }
                } label: { Image(systemName: "paperplane.fill") }
                .accessibilityLabel("Отправить")
                .disabled(to.isEmpty || undoActive)
            }
        }
    }

    // MARK: - Sections

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(minWidth: 48, alignment: .leading)
    }

    private var senderPicker: some View {
        Menu {
            Button("\(senderEmail) (Основной)") { selectedSender = senderEmail }
            ForEach(vm.aliases) { alias in
                Button(alias.email) { selectedSender = alias.email }
            }
        } label: {
            HStack(spacing: 12) {
                fieldLabel("От")
                Text(selectedSender.isEmpty ? senderEmail : selectedSender)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if !vm.aliases.isEmpty {
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }
            .frame(minHeight: 54)
        }
        .buttonStyle(.plain)
        .disabled(vm.aliases.isEmpty)
    }

    private var editingTools: some View {
        VStack(spacing: 4) {
            if showFormatting {
                formattingBar
                Divider()
            }
            HStack(spacing: 4) {
                Button { showFormatting.toggle() } label: {
                    Image(systemName: "textformat")
                        .frame(width: 44, height: 44)
                        .background(showFormatting ? Color.primary.opacity(0.10) : .clear, in: Circle())
                }
                .accessibilityLabel("Форматирование")
                .accessibilityAddTraits(showFormatting ? .isSelected : [])
                PhotosPicker(selection: $photoItems, matching: .images) {
                    Image(systemName: "photo").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Добавить фото")
                Button { showFileImporter = true } label: {
                    Image(systemName: "paperclip").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Прикрепить файл")
                Spacer()
                if focus != nil {
                    Button { focus = nil } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Скрыть клавиатуру")
                }
            }
            .font(.body.weight(.medium))
            .buttonStyle(.plain)
        }
        .padding(6)
        .mailControlBar()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var formattingBar: some View {
        HStack(spacing: 4) {
            formatButton("B", weight: .bold) { bodyText += "<b>текст</b>" }
            formatButton("I", italic: true) { bodyText += "<i>курсив</i>" }
            formatButton("U", underline: true) { bodyText += "<u>подчёркнутый</u>" }
            iconFormatButton("list.bullet") { bodyText += "<br>• Пункт 1<br>• Пункт 2" }
            iconFormatButton("text.quote") { bodyText += "<br><blockquote>Цитата</blockquote>" }
            Spacer()
        }

    }

    private func formatButton(_ label: String, weight: Font.Weight = .regular,
                              italic: Bool = false, underline: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 16, weight: weight))
                .italic(italic)
                .underline(underline)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    private func iconFormatButton(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    private var bodyEditor: some View {
        ZStack(alignment: .topLeading) {
            if bodyText.isEmpty {
                Text("Текст письма")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 10)
            }
            TextEditor(text: $bodyText)
                .focused($focus, equals: .body)
                .font(.body)
                .lineSpacing(4)
                .frame(height: 300)
                .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, -4)
        .padding(.bottom, 14)
    }

    private var signaturePreview: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Подпись")
                .font(.caption2).foregroundStyle(.secondary)
            Text(vm.signature
                .replacingOccurrences(of: "<p>", with: "")
                .replacingOccurrences(of: "</p>", with: "")
                .replacingOccurrences(of: "<br>", with: " "))
                .font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.bottom, 14)
    }

    private var attachmentList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Прикреплённые файлы (\(attachments.count)):")
                .font(.subheadline).fontWeight(.semibold)
            ForEach(attachments) { attach in
                HStack {
                    Image(systemName: "doc")
                    Text(attach.fileName).font(.subheadline).lineLimit(1)
                    Spacer()
                    Text(DateUtils.formatFileSize(attach.fileSize))
                        .font(.caption).foregroundStyle(.secondary)
                    Button {
                        attachments.removeAll { $0.id == attach.id }
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .mailPanel()
            }
        }
    }

    // MARK: - Actions

    private func sendMessage() async {
        if to.isEmpty {
            Haptics.error()
            errorText = "Укажите хотя бы одного получателя"
            return
        }
        if confirmSend {
            showConfirmSend = true
            return
        }
        await beginSend()
    }

    /// Окно отмены («undo_send»): письмо реально уходит через N секунд,
    /// до этого отправку можно отменить баннером внизу экрана.
    private func beginSend() async {
        let window = Prefs.undoSeconds
        guard window > 0 else {
            await deliverNow()
            return
        }
        undoActive = true
        undoCountdown = window
        undoTask?.cancel()
        undoTask = Task {
            while undoCountdown > 0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                undoCountdown -= 1
            }
            guard !Task.isCancelled else { return }
            undoActive = false
            await deliverNow()
        }
    }

    private func cancelUndoSend() {
        undoTask?.cancel()
        undoTask = nil
        undoActive = false
        Haptics.warning()
    }

    private func deliverNow() async {
        let error = await vm.send(recipients: to, subject: subject, body: bodyText,
                                attachments: attachments, isDraft: false,
                                isReply: replyMode, from: selectedSender)
        if error == nil {
            Haptics.success()
            autoSaveTask?.cancel()
            dismiss()
        } else if let err = error {
            Haptics.error()
            let lower = err.lowercased()
            if lower.contains("недоступн") || lower.contains("disabled") || lower.contains("спам") || lower.contains("spam") {
                showSendDisabled = true
            } else {
                errorText = err
            }
        }
    }

    private func saveDraft() async {
        let error = await vm.send(recipients: to, subject: subject, body: bodyText,
                                attachments: attachments, isDraft: true,
                                isReply: replyMode, from: selectedSender)
        if error == nil {
            Haptics.light()
            autoSaveTask?.cancel()
            dismiss()
        } else {
            Haptics.error()
            errorText = error
        }
    }

    private func loadSelectedPhotos() {
        let items = photoItems
        guard !items.isEmpty else { return }
        Task {
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let stamp = Int64(Date().timeIntervalSince1970 * 1000) &+ Int64.random(in: 100...99999)
                    let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    let name = "photo_\(stamp).\(ext)"
                    attachments.append(Attachment(
                        id: stamp,
                        fileName: name,
                        fileSize: Int64(data.count),
                        fileExtension: ext,
                        content: data.base64EncodedString()))
                }
            }
            photoItems = []
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { continue }
                attachments.append(Attachment(
                    fileName: url.lastPathComponent,
                    fileSize: Int64(data.count),
                    fileExtension: url.pathExtension,
                    content: data.base64EncodedString()))
            }
        case .failure(let error):
            errorText = error.localizedDescription
        }
    }
}
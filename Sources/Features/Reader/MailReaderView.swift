import SwiftUI
@preconcurrency import WebKit
import UIKit

struct MailReaderView: View {
    let mailId: Int64
    var siblingIds: [Int64] = []
    var onChange: () -> Void = {}

    @StateObject private var vm = ReaderViewModel()
    @FocusState private var isReplyFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var showRecipients = false
    @State private var showFolderPicker = false
    @State private var composeSeed: ComposeSeed?
    @State private var shareItems: [Any]? = nil
    @State private var webViewHeight: CGFloat = 300
    @State private var currentMailId: Int64
    @State private var dragOffset: CGFloat = 0

    @State private var downloadingAttachmentIds: Set<Int64> = []
    @State private var downloadError: String?
    @State private var otpCopied = false
    @State private var showSnoozePicker = false

    @AppStorage("mail_font_size") private var mailFontSize: MailFontSize = .medium
    @AppStorage("block_remote_images") private var blockRemoteImages = false

    init(mailId: Int64, siblingIds: [Int64] = [], onChange: @escaping () -> Void = {}) {
        self.mailId = mailId
        self.siblingIds = siblingIds
        self.onChange = onChange
        _currentMailId = State(initialValue: mailId)
    }

    private var hasPrev: Bool {
        guard !vm.isQuickReplying, let idx = siblingIds.firstIndex(of: currentMailId) else { return false }
        return idx > 0
    }
    private var hasNext: Bool {
        guard !vm.isQuickReplying, let idx = siblingIds.firstIndex(of: currentMailId) else { return false }
        return idx < siblingIds.count - 1
    }

    var body: some View {
        Group {
            if vm.isLoading && vm.details == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let mail = vm.details {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            headerCard(mail)
                            if let code = vm.otpCode {
                                otpBanner(code)
                            }
                            ReaderWebView(html: styledHTML,
                                          dynamicHeight: $webViewHeight)
                                .id(currentMailId)
                                .frame(height: max(webViewHeight, 150))
                            attachmentsBar(mail)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)

                    VStack(spacing: 0) {
                        if !isReplyFocused {
                            actionBar
                            Divider().padding(.horizontal, 16)
                        }
                        quickReplyBar
                    }
                    .mailControlBar()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .offset(x: dragOffset)
                .gesture(swipeGesture)
            } else if vm.loadFailed {
                errorState(
                    icon: "wifi.exclamationmark",
                    title: "Не удалось загрузить письмо",
                    subtitle: vm.loadErrorMessage,
                    retryTitle: "Повторить")
            } else {
                EmptyStateView(
                    icon: "tray.full",
                    title: "Письмо не найдено",
                    subtitle: "Возможно, оно было удалено или перемещено")
            }
        }
        .background { MailBackdrop() }
        .navigationTitle("Письмо")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let index = siblingIds.firstIndex(of: currentMailId), siblingIds.count > 1 {
                ToolbarItem(placement: .principal) {
                    Text("\(index + 1) из \(siblingIds.count)")
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button(action: navigatePrev) { Image(systemName: "chevron.up") }
                        .disabled(!hasPrev)
                        .accessibilityLabel("Предыдущее письмо")
                    Button(action: navigateNext) { Image(systemName: "chevron.down") }
                        .disabled(!hasNext)
                        .accessibilityLabel("Следующее письмо")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) { moreMenu }
        }
        .sheet(isPresented: $showFolderPicker) { folderPicker }
        .sheet(item: $composeSeed) { seed in ComposeView(seed: seed) }
        .sheet(isPresented: $showSnoozePicker) {
            SnoozeDatePickerSheet { date in
                Task {
                    await vm.snoozeCurrent(until: date)
                    onChange()
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { shareItems != nil },
            set: { if !$0 { shareItems = nil } }
        )) {
            if let items = shareItems {
                ShareSheet(activityItems: items)
            }
        }
        .alert("Ошибка", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
        .alert("Не удалось скачать вложение", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK", role: .cancel) { downloadError = nil }
        } message: {
            Text(downloadError ?? "")
        }
        .task { await vm.load(mailId: currentMailId) }
        .onChange(of: currentMailId) { newId in
            otpCopied = false
            showRecipients = false
            isReplyFocused = false
            webViewHeight = 300
            Task { await vm.load(mailId: newId) }
        }
        .onDisappear { onChange() }
    }

    // MARK: - Error state

    private func errorState(icon: String, title: String, subtitle: String?, retryTitle: String?) -> some View {
        EmptyStateView(
            icon: icon,
            title: title,
            subtitle: subtitle,
            actionTitle: retryTitle,
            action: {
                Task { await vm.load(mailId: currentMailId) }
            })
    }

    // MARK: - Action Bar (Apple Mail pattern)

    private var actionBar: some View {
        HStack(spacing: 0) {
            actionButton(icon: "arrowshape.turn.up.left", label: "Ответить") {
                composeSeed = replySeed()
            }
            actionButton(icon: "arrowshape.turn.up.right", label: "Переслать") {
                composeSeed = forwardSeed()
            }
            actionButton(icon: "star", label: "Важное") {
                Task { await vm.markImportant() }
            }
            actionButton(icon: "folder", label: "Папка") {
                showFolderPicker = true
            }
            actionButton(icon: "trash", label: "Удалить") {
                Task { if await vm.deleteCurrent() { dismiss() } }
            }
        }
        .padding(.vertical, 4)
    }

    private func actionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .foregroundStyle(icon == "trash" ? Color.red : Color.primary)
                .accessibilityLabel(label)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Swipe navigation

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 50)
            .onChanged { value in
                dragOffset = value.translation.width * 0.3
            }
            .onEnded { value in
                let threshold: CGFloat = 80
                withAnimation(.easeOut(duration: 0.2)) { dragOffset = 0 }
                if value.translation.width < -threshold, hasNext {
                    navigateNext()
                } else if value.translation.width > threshold, hasPrev {
                    navigatePrev()
                }
            }
    }

    private func navigateNext() {
        guard !vm.isQuickReplying, let idx = siblingIds.firstIndex(of: currentMailId), idx < siblingIds.count - 1 else { return }
        Haptics.light()
        currentMailId = siblingIds[idx + 1]
    }

    private func navigatePrev() {
        guard !vm.isQuickReplying, let idx = siblingIds.firstIndex(of: currentMailId), idx > 0 else { return }
        Haptics.light()
        currentMailId = siblingIds[idx - 1]
    }

    private var quickReplyBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Быстрый ответ…", text: $vm.quickReplyText, axis: .vertical)
                .lineLimit(1...4)
                .focused($isReplyFocused)
                .disabled(vm.isQuickReplying)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .submitLabel(.done)

            Button {
                Task {
                    isReplyFocused = false
                    let success = await vm.sendQuickReply()
                    if success {
                        onChange()
                    }
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(vm.quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              ? Color.secondary.opacity(0.3)
                              : Color.accentColor)
                        .frame(width: 36, height: 36)

                    if vm.isQuickReplying {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: -1, y: 1)
                    }
                }
            }
            .accessibilityLabel("Отправить быстрый ответ")
            .disabled(vm.quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.isQuickReplying)
            .buttonStyle(.plain)
        }
        .padding(.trailing, 10)
        .padding(.leading, 4)
        .padding(.vertical, 9)
    }

    private var moreMenu: some View {
        Menu {
            Button { composeSeed = replySeed() } label: {
                Label("Ответить", systemImage: "arrowshape.turn.up.left")
            }
            Button { composeSeed = forwardSeed() } label: {
                Label("Переслать", systemImage: "arrowshape.turn.up.right")
            }
            Divider()
            Button { Task { await vm.markImportant() } } label: {
                Label("Пометить как важное", systemImage: "star")
            }
            Button { showFolderPicker = true } label: {
                Label("Переместить в папку", systemImage: "folder")
            }
            Menu {
                ForEach(SnoozePreset.allCases) { preset in
                    Button {
                        Task {
                            await vm.snoozeCurrent(until: preset.date())
                            onChange()
                        }
                    } label: {
                        Label(preset.title, systemImage: preset.systemImage)
                    }
                }
                Divider()
                Button {
                    showSnoozePicker = true
                } label: {
                    Label("Своё время…", systemImage: "calendar.badge.clock")
                }
            } label: {
                Label("Отложить", systemImage: "clock")
            }
            Button {
                Haptics.warning()
                Task { await vm.blockSender() }
            } label: {
                Label("Заблокировать отправителя", systemImage: "hand.raised")
            }
            Divider()
            Button { exportAsImage() } label: {
                Label("Поделиться как изображение (PNG)", systemImage: "photo")
            }
            Button { exportAsPDF() } label: {
                Label("Экспортировать в PDF", systemImage: "doc.richtext")
            }
            Divider()
            Button(role: .destructive) { Task { await vm.report("spam") } } label: {
                Label("Пожаловаться на спам", systemImage: "exclamationmark.octagon")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
    }

    private func quotedBody(_ d: MailDetails) -> String {
        let header = "<b>От:</b> \(d.getDisplayNameSafe()) &lt;\(d.fromEmail ?? "")&gt;<br>"
            + "<b>Кому:</b> \(d.to ?? "")<br>"
            + "<b>Дата:</b> \(DateUtils.formatDate(d.createdAt))<br>"
            + "<b>Тема:</b> \(d.subject ?? "")<br><br>"
        return "<br><br><blockquote style=\"margin-left:10px;padding-left:10px;border-left:3px solid #ccc;color:#555;\">"
            + header + vm.html + "</blockquote>"
    }

    private func replySeed() -> ComposeSeed {
        guard let d = vm.details else { return ComposeSeed() }
        let subject = d.getDisplaySubjectSafe()
        let re = subject.lowercased().hasPrefix("re:") ? subject : "Re: \(subject)"
        return ComposeSeed(to: d.fromEmail ?? "", subject: re, body: quotedBody(d))
    }

    private func forwardSeed() -> ComposeSeed {
        guard let d = vm.details else { return ComposeSeed() }
        let subject = d.subject ?? d.getDisplaySubjectSafe()
        let fwd = subject.lowercased().hasPrefix("fwd:") ? subject : "Fwd: \(subject)"
        return ComposeSeed(to: "", subject: fwd, body: quotedBody(d))
    }

    private func headerCard(_ mail: MailDetails) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(mail.getDisplaySubjectSafe())
                .font(.title2.bold())
                .tracking(-0.4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Button {
                showRecipients.toggle()
            } label: {
                HStack(spacing: 12) {
                    AvatarView(email: mail.fromEmail ?? mail.sender ?? "",
                               displayName: mail.getDisplayNameSafe(), size: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(mail.getDisplayNameSafe())
                                .font(.headline)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(DateUtils.formatDateRelative(mail.createdAt))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .layoutPriority(1)
                        }
                        Text(mail.fromEmail ?? mail.sender ?? "")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(showRecipients ? nil : 1)
                            .truncationMode(.middle)
                    }
                    Image(systemName: showRecipients ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(showRecipients ? "Скрыть подробности" : "Показать подробности")
            if showRecipients {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Кому: \(mail.to ?? "")")
                    Text(DateUtils.formatDate(mail.createdAt))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    @ViewBuilder
    private func attachmentsBar(_ mail: MailDetails) -> some View {
        let attachments = mail.validAttachments()
        if !attachments.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                Text("Вложения (\(attachments.count)):")
                    .font(.subheadline).fontWeight(.bold)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { attach in
                            HStack(spacing: 6) {
                                Button {
                                    // Тап по вложению скачивает файл и открывает
                                    // системный share sheet — без передачи токена в браузер.
                                    Task { await downloadAttachment(attach) }
                                } label: {
                                    Label("\(attach.fileName) (\(DateUtils.formatFileSize(attach.fileSize)))",
                                          systemImage: "paperclip")
                                        .font(.caption)
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(Color.secondary.opacity(0.12))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    Task { await downloadAttachment(attach) }
                                } label: {
                                    Group {
                                        if downloadingAttachmentIds.contains(attach.id) {
                                            ProgressView()
                                                .controlSize(.small)
                                        } else {
                                            Image(systemName: "square.and.arrow.down")
                                        }
                                    }
                                    .font(.caption)
                                    .frame(width: 32, height: 32)
                                    .background(Color.secondary.opacity(0.12))
                                    .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .disabled(downloadingAttachmentIds.contains(attach.id))
                                .accessibilityLabel("Скачать \(attach.fileName)")
                            }
                        }
                    }
                }
            }
            .padding()
        }
    }

    private var folderPicker: some View {
        NavigationStack {
            List(vm.folders) { folder in
                Button {
                    Task { await vm.move(toFolder: folder) }
                    showFolderPicker = false
                } label: {
                    Label(folder.name, systemImage: "folder")
                }
            }
            .navigationTitle("Выберите папку")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { showFolderPicker = false }
                }
            }
        }
    }

    private func attachmentURL(_ attach: Attachment) -> URL? {
        let token = KeychainManager.shared.getToken() ?? ""
        let datePart = String(attach.createdAt.split(separator: "T").first ?? "")
        let path = "https://cdn.xyecoc.com/data/attachments/mails/\(datePart)/\(attach.id).\(attach.fileExtension)?token=\(token)"
        return URL(string: path)
    }

    // MARK: - OTP code chip

    private func otpBanner(_ code: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "123.rectangle")
                .font(.title3)
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("Найден код подтверждения")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(code)
                    .font(.title3.monospaced().bold())
                    .textSelection(.enabled)
            }

            Spacer()

            Button {
                Haptics.success()
                ClipboardManager.shared.copySecurely(text: code)
                otpCopied = true
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    otpCopied = false
                }
            } label: {
                Label(otpCopied ? "Скопировано" : "Копировать",
                      systemImage: otpCopied ? "checkmark" : "doc.on.doc")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(otpCopied ? Color.green.opacity(0.18) : Color.accentColor.opacity(0.15))
                    .foregroundStyle(otpCopied ? Color.green : Color.accentColor)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(otpCopied)
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding([.horizontal, .top])
    }

    // MARK: - Attachment download

    /// Downloads the attachment from the CDN into a temporary file and opens
    /// the system share sheet, so the file can be saved to Files/Photos.
    private func downloadAttachment(_ attach: Attachment) async {
        guard let url = attachmentURL(attach) else {
            downloadError = "Не удалось построить ссылку на файл"
            return
        }
        downloadingAttachmentIds.insert(attach.id)
        defer { downloadingAttachmentIds.remove(attach.id) }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode), !data.isEmpty else {
                downloadError = "Сервер вернул ошибку \((response as? HTTPURLResponse)?.statusCode ?? -1)"
                return
            }

            let name = sanitizedFileName(for: attach)
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("Attachments", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent(uniqueFileName(name, in: dir))
            try data.write(to: fileURL, options: .atomic)

            Haptics.light()
            shareItems = [fileURL]
        } catch {
            downloadError = error.localizedDescription
        }
    }

    private func sanitizedFileName(for attach: Attachment) -> String {
        var name = attach.fileName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = "attachment.\(attach.fileExtension.isEmpty ? "bin" : attach.fileExtension)"
        }
        return name
    }

    private func uniqueFileName(_ name: String, in dir: URL) -> String {
        var candidate = name
        var counter = 1
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
            let ext = (name as NSString).pathExtension
            let base = (name as NSString).deletingPathExtension
            candidate = ext.isEmpty
                ? "\(base)-\(counter)"
                : "\(base)-\(counter).\(ext)"
            counter += 1
        }
        return candidate
    }

    private func exportAsImage() {
        guard let details = vm.details else { return }
        if let image = EmailExportService.shared.renderToImage(details: details, bodyText: vm.html) {
            shareItems = [image]
        }
    }

    private func exportAsPDF() {
        guard let details = vm.details else { return }
        if let pdfURL = EmailExportService.shared.renderToPDF(details: details, bodyText: vm.html) {
            shareItems = [pdfURL]
        }
    }

    private var styledHTML: String {
        let dark = colorScheme == .dark
        let textColor = dark ? "#E0E0E0" : "#212121"
        let bgColor = dark ? "#0B1016" : "#F3F6F9"
        let linkColor = dark ? "#8AB4F8" : "#1A73E8"
        return """
        <!DOCTYPE html><html><head>\
        <meta http-equiv="Content-Security-Policy" content="\(MailContentPolicy.contentSecurityPolicy(blockRemoteImages: blockRemoteImages))">\
        <meta name="referrer" content="no-referrer">\
        <meta name="viewport" content="width=device-width, initial-scale=1.0">\
        <style>\
        html { margin: 0; padding: 0; } body { margin: 0; padding: 20px; background-color: \(bgColor); color: \(textColor); \
        font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: \(mailFontSize.points)px; line-height: 1.6; \
        word-break: break-word; }\
        img { max-width: 100% !important; height: auto !important; border-radius: 8px; }\
        table { max-width: 100% !important; }\
        a { color: \(linkColor); text-decoration: underline; }\
        blockquote { margin: 12px 0; padding-left: 12px; border-left: 3px solid #888; color: #888; }\
        </style></head><body>\(vm.html)</body></html>
        """
    }
}

struct ReaderWebView: UIViewRepresentable {
    let html: String
    @Binding var dynamicHeight: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsLinkPreview = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html

        // Never install mailbox credentials in the renderer.
        webView.loadHTMLString(html, baseURL: URL(string: "https://cdn.xyecoc.com/"))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: ReaderWebView
        var loadedHTML: String?

        init(parent: ReaderWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") { result, _ in
                if let height = result as? CGFloat, height > 0 {
                    DispatchQueue.main.async {
                        self.parent.dynamicHeight = height
                    }
                }
            }
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .other,
               navigationAction.targetFrame?.isMainFrame == true,
               url.absoluteString == "about:blank" || url.absoluteString == "https://cdn.xyecoc.com/" {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated,
               MailContentPolicy.allowsExternalLink(url) {
                UIApplication.shared.open(url)
            }
        }
    }
}

extension MailDetails {
    func getDisplayNameSafe() -> String {
        if let n = fromName, !n.isEmpty { return n }
        if let s = sender, !s.isEmpty { return s }
        if let e = fromEmail, !e.isEmpty { return e }
        return "Неизвестный"
    }
    func getDisplaySubjectSafe() -> String {
        if let s = subject, !s.isEmpty { return s }
        if let sn = snippet, !sn.isEmpty { return sn }
        return "Без темы"
    }
}

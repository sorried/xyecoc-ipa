import SwiftUI
import Combine

@MainActor
final class ReaderViewModel: ObservableObject {
    @Published var details: MailDetails?
    @Published var html: String = ""
    @Published var otpCode: String?
    @Published var isLoading = false
    @Published var loadFailed = false
    @Published var loadErrorMessage: String?
    @Published var isQuickReplying = false
    @Published var quickReplyText = ""
    @Published var errorMessage: String?
    @Published var folders: [Folder] = []
    @Published var tags: [Tag] = []

    private let repo = MailRepository()
    private let settingsRepo = SettingsRepository()
    private let db = MailDatabase.shared

    private var selectedMailId: Int64?
    private var replyDrafts: [Int64: String] = [:]
    private var loadID = UUID()

    func load(mailId: Int64) async {
        let requestID = UUID()
        loadID = requestID
        if selectedMailId != mailId {
            if let previous = selectedMailId {
                replyDrafts[previous] = quickReplyText.isEmpty ? nil : quickReplyText
            }
            selectedMailId = mailId
            quickReplyText = replyDrafts.removeValue(forKey: mailId) ?? ""
            details = nil
            otpCode = nil
            html = ""
        }
        isLoading = true
        loadFailed = false
        loadErrorMessage = nil
        folders = await db.folders()
        tags = await db.tags()

        let cached = await db.cachedHtml(mailId: mailId)
        guard loadID == requestID else { return }
        html = cached ?? ""

        let response = await repo.fetchMailDetails(mailId: mailId)
        guard loadID == requestID else { return }
        if let d = response.mailDetails() {
            details = d
            let body = await repo.fetchMailBodyHtml(mailId: mailId)
            guard loadID == requestID else { return }
            if !body.isEmpty {
                html = body
                await db.cacheHtml(mailId: mailId, html: body)
            } else if let message = d.message, !message.isEmpty {
                html = message
            } else if html.isEmpty {
                html = "<p style=\"font-family:sans-serif;font-size:16px;color:#333;line-height:1.5;\">\(d.snippet ?? "")</p>"
            }
            await db.setRead(mailId, true)
        } else {
            loadFailed = true
            loadErrorMessage = response.message
        }
        guard loadID == requestID else { return }
        otpCode = OTPDetector.extractCode(from: html)
        isLoading = false
    }

    func sendQuickReply() async -> Bool {
        let trimmed = quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let mail = details else { return false }

        let rawRecipient: String = {
            if let from = mail.fromEmail, !from.isEmpty {
                return from
            }
            return mail.sender ?? ""
        }()

        guard !rawRecipient.isEmpty else {
            errorMessage = "Не удалось определить адрес получателя"
            return false
        }

        let baseSubject = mail.getDisplaySubjectSafe()
        let replySubject = baseSubject.lowercased().hasPrefix("re:") ? baseSubject : "Re: \(baseSubject)"

        isQuickReplying = true
        defer { isQuickReplying = false }

        var fullMessage = trimmed
        let respProfile = await settingsRepo.getProfile()
        if respProfile.isSuccess(),
           let profile = respProfile.decodeData(as: UserAccount.self),
           !profile.signature.isEmpty, profile.signatureReply {
            fullMessage = "\(fullMessage)<br><br>\(profile.signature)"
        }

        let resp = await repo.sendMail(
            recipients: [rawRecipient],
            subject: replySubject,
            messageHtml: fullMessage,
            attachments: [],
            isDraft: false
        )

        if resp.isSuccess() {
            quickReplyText = ""
            return true
        } else {
            errorMessage = resp.message ?? "Не удалось отправить ответ"
            return false
        }
    }

    func deleteCurrent() async -> Bool {
        guard let id = details?.id else { return false }
        let folder = await db.mail(id: id)?.folder
        let response = await repo.performMailAction(mailId: id, action: "delete", folder: folder)
        errorMessage = response.mailError
        return response.mailError == nil
    }

    func markImportant() async {
        guard let id = details?.id else { return }
        let response = await repo.performMailAction(mailId: id, action: "important")
        errorMessage = response.mailError
    }

    func move(toFolder folder: Folder) async {
        guard let id = details?.id else { return }
        let response = await repo.performMailAction(mailId: id, action: "move-to-folder", value: .string(folder.name))
        errorMessage = response.mailError
    }

    /// Локальное откладывание открытого письма.
    func snoozeCurrent(until date: Date) async {
        guard let id = details?.id else { return }
        await db.snooze(mailId: id, until: date)
    }

    func blockSender() async {
        guard let id = details?.id else { return }
        // Локальный чёрный список: письмо исчезает из списков сразу.
        if let email = details?.fromEmail, !email.isEmpty {
            BlockedSendersStore.block(email)
        } else if let sender = details?.sender, !sender.isEmpty {
            BlockedSendersStore.block(sender)
        }
        _ = await repo.blockSender(mailId: id)
    }

    func report(_ type: String) async {
        guard let id = details?.id else { return }
        _ = await repo.reportViolation(mailId: id, type: type)
    }
}

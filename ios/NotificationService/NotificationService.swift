import Intents
import UserNotifications

/// iOS hands each push here before showing it, which is the moment to decrypt it.
final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        handler = contentHandler
        original = request.content
        // If anything here fails, show iPush's "New message" placeholder. A vague alert beats none.
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
              let sealed = content.userInfo["e"] as? String,
              let key = try? Keychain.read(.pushKey),
              let message = try? PushMessage(sealed: sealed, key: key)
        else { return contentHandler(request.content) }

        content.title = message.title
        content.body = message.message
        content.threadIdentifier = "app-\(message.appid)"
        // So tapping the alert can open this message.
        content.userInfo["id"] = message.id
        content.userInfo["appid"] = message.appid
        contentHandler(withIcon(content, app: message.appid))
    }

    /// iOS only swaps the picture on an alert for messages from a "person". So each Gotify app with an icon
    /// is introduced as one, named after the title so the words stay exactly as sent.
    private func withIcon(_ content: UNNotificationContent, app: Int) -> UNNotificationContent {
        guard let data = IconStore.icon(for: app) else { return content }
        let id = "app-\(app)"
        let image = INImage(imageData: data)
        let sender = INPerson(
            personHandle: INPersonHandle(value: id, type: .unknown), nameComponents: nil,
            displayName: content.title, image: image, contactIdentifier: nil, customIdentifier: id)
        let intent = INSendMessageIntent(
            recipients: nil, outgoingMessageType: .outgoingMessageText, content: content.body,
            speakableGroupName: nil, conversationIdentifier: id, serviceName: nil, sender: sender, attachments: nil)
        intent.setImage(image, forParameterNamed: \.sender)
        return (try? content.updating(from: intent)) ?? content
    }

    override func serviceExtensionTimeWillExpire() {
        if let original { handler?(original) }
    }
}

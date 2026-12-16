import UserNotifications

/// Opens a sealed alert before it's shown. If it can't (another Mac's key, a damaged alert), the plain
/// "An agent needs you" from the relay stays, without Allow and Deny.
final class AlertService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let c = request.content.mutableCopy() as! UNMutableNotificationContent
        guard let e = c.userInfo["e"] as? String, let key = AlertKey.load(), let a = AgentAlert(sealed: e, with: key) else {
            c.categoryIdentifier = ""
            return contentHandler(c)
        }
        c.title = a.title
        c.body = a.body
        c.threadIdentifier = a.workspace
        contentHandler(c)
    }
}

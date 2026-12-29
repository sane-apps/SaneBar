import Foundation
import SafariServices

public final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    public func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem
        let message: [String: Any]
        if #available(iOS 17.0, macOS 14.0, *) {
            message = request?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        } else {
            message = request?.userInfo?["message"] as? [String: Any] ?? [:]
        }

        SaneBarSharedStorage.recordExtensionReport(at: SaneBarSharedStorage.extensionReportFileURL())
        let replyPayload = SaneBarSharedStorage.handleNativeMessage(
            message,
            defaults: SaneBarSharedStorage.defaults(),
            iCloud: nil,
            fileURL: SaneBarSharedStorage.groupSettingsFileURL(),
            isPro: SaneBarSharedStorage.isProUnlocked()
        )

        let response = NSExtensionItem()
        if #available(iOS 17.0, macOS 14.0, *) {
            response.userInfo = [SFExtensionMessageKey: replyPayload]
        } else {
            response.userInfo = ["message": replyPayload]
        }
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}

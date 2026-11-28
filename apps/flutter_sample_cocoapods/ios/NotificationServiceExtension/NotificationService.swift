//
//  NotificationService.swift
//  NotificationServiceExtension
//

import CioMessagingPushFCM
import UserNotifications

class NotificationService: UNNotificationServiceExtension {
    
    var contentHandler: ((UNNotificationContent) -> Void)?
    var bestAttemptContent: UNMutableNotificationContent?
    
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        print("NotificationService didReceive called")

        MessagingPushFCM.initializeForExtension(
            withConfig: MessagingPushConfigBuilder(cdpApiKey: Env.cdpApiKey)
                .logLevel(.debug)
                .appGroupId("group.io.customer.testbed.flutter.cocoapods")
                .build()
        )
        
        // Returns false for a push Customer.io didn't send (for example from another push provider) and never
        // calls the handler for it, so deliver that push unchanged.
        if !MessagingPush.shared.didReceive(request, withContentHandler: contentHandler) {
            contentHandler(request.content)
        }
    }
    
    override func serviceExtensionTimeWillExpire() {
        // Called just before the extension will be terminated by the system.
        // Use this as an opportunity to deliver your "best attempt" at modified content, otherwise the original push payload will be used.
        MessagingPush.shared.serviceExtensionTimeWillExpire()
    }
    
}

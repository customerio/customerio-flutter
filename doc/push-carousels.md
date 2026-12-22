# Push carousels

A push carousel is one push notification with 2 to 5 cards. Each card has an image, and optionally a title, a subtitle
and a link. People expand the notification, move between the cards, and tap one to open its link.

A device that can't show the cards shows the push's ordinary title, body and image instead. That covers older versions
of your app, iOS apps without the extension below, and carousels where fewer than two card images load.

## Android

Nothing to add. The SDK shows the carousel when the person expands the notification.

## iOS

iOS shows the cards in a Notification Content Extension. Before you add it, you need:

- The Notification Service Extension that [rich push](../README.md#rich-push) uses, which downloads the card images.
- An App Group that your app and that extension share, passed to `.appGroupId()` on `MessagingPushConfigBuilder` in both.
  The new extension uses it to tell your app which card a person tapped.

1. Open `ios/Runner.xcworkspace` in Xcode and add a **Notification Content Extension** target (**File > New > Target**).
   These steps call it `PushCarouselContentExtension`. Set its **Minimum Deployments** to match your app's, and delete
   the `MainInterface.storyboard` file Xcode created.
2. Link customerio-ios's `MessagingPushCarousel` product to the new target only, the way your app gets its other iOS
   dependencies:
   - **Swift Package Manager:** under **General > Frameworks and Libraries**, add **MessagingPushCarousel**. If
     customerio-ios isn't in your project's **Package Dependencies** yet, add it as the
     [migration guide](migrate-5-to-6.md#notification-service-extension) describes for the Notification Service
     Extension.
   - **CocoaPods:** add the target to `ios/Podfile` and run `pod install`:

     ```ruby
     target 'PushCarouselContentExtension' do
       use_frameworks!
       pod 'customer_io_richpush/carousel', :path => '.symlinks/plugins/customer_io/ios'
     end
     ```

3. Under **Signing & Capabilities**, add the **App Groups** capability to the new target and select the App Group your
   app uses.
4. Replace the contents of `NotificationViewController.swift`, returning your own App Group:

   ```swift
   import CioMessagingPushCarousel

   class NotificationViewController: PushCarouselViewController {
       override var appGroupId: String? { "group.com.example.myapp.cio" }
   }
   ```

5. Replace the `NSExtension` entry in the target's `Info.plist`:

   ```xml
   <key>NSExtension</key>
   <dict>
       <key>NSExtensionAttributes</key>
       <dict>
           <key>UNNotificationExtensionCategory</key>
           <string>io.customer.push.carousel.v1</string>
           <key>UNNotificationExtensionDefaultContentHidden</key>
           <true/>
           <key>UNNotificationExtensionInitialContentSizeRatio</key>
           <real>0.7</real>
           <key>UNNotificationExtensionUserInteractionEnabled</key>
           <true/>
       </dict>
       <key>NSExtensionPointIdentifier</key>
       <string>com.apple.usernotifications.content-extension</string>
       <key>NSExtensionPrincipalClass</key>
       <string>$(PRODUCT_MODULE_NAME).NotificationViewController</string>
   </dict>
   ```

After a person updates your app, they need to open it once before they can see carousels.

### If your app sets its own notification categories

The SDK registers the `io.customer.push.carousel.v1` category when your app starts. Setting notification categories
replaces all of them, so if your app sets its own later, include that one too. With `flutter_local_notifications`, add
`DarwinNotificationCategory('io.customer.push.carousel.v1')` to the `notificationCategories` you pass.

### If your app handles push taps itself

By default the SDK opens the tapped card's link and records *Opened* with the card. If you turned
`autoTrackPushEvents` off, `CustomerIO.instance.trackMetric` records *Opened* without the card. To record the card, call
`MessagingPush.shared.pushCarouselSelection` and `MessagingPush.shared.trackCarouselCardOpened` from your
`AppDelegate.swift`, as the [iOS guide](https://docs.customer.io/integrations/sdk/ios/push/push-carousel/#handle-card-taps)
shows. That guide also covers translating the carousel's VoiceOver labels.

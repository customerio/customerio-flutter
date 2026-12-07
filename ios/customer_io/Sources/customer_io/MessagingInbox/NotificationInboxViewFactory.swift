import Flutter
import Foundation
import UIKit

/// Factory for the standalone Jist-rendered notification inbox message list
/// (`NotificationInboxView`).
class NotificationInboxViewFactory: NSObject, FlutterPlatformViewFactory {
    func create(
        withFrame frame: CGRect,
        viewIdentifier _: Int64,
        arguments _: Any?
    ) -> FlutterPlatformView {
        return NotificationInboxPlatformView(frame: frame)
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        return FlutterStandardMessageCodec.sharedInstance()
    }
}

/// Factory for the standalone notification inbox bell `NotificationInboxBell`.
class NotificationInboxBellViewFactory: NSObject, FlutterPlatformViewFactory {
    private weak var messenger: FlutterBinaryMessenger?

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        super.init()
    }

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments _: Any?
    ) -> FlutterPlatformView {
        return NotificationInboxBellPlatformView(
            frame: frame,
            viewIdentifier: viewId,
            binaryMessenger: messenger
        )
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        return FlutterStandardMessageCodec.sharedInstance()
    }
}

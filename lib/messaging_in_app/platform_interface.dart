import 'dart:async';

import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../customer_io_enums.dart';
import '../customer_io_inapp.dart';
import 'inbox_event_listener.dart';
import 'inbox_message.dart';
import 'method_channel.dart';
import 'notification_inbox.dart';

/// The default instance of [CustomerIOMessagingInAppPlatform] to use
///
/// Platform-specific plugins should override this with their own
/// platform-specific class that extends [CustomerIOMessagingInAppPlatform]
/// when they register themselves.
///
/// Defaults to [CustomerIOMessagingInAppMethodChannel]
abstract class CustomerIOMessagingInAppPlatform extends PlatformInterface {
  CustomerIOMessagingInAppPlatform() : super(token: _token);

  static final Object _token = Object();

  static CustomerIOMessagingInAppPlatform _instance =
      CustomerIOMessagingInAppMethodChannel();

  static CustomerIOMessagingInAppPlatform get instance => _instance;

  static set instance(CustomerIOMessagingInAppPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  NotificationInbox? _inboxInstance;

  /// Access to the notification inbox for managing inbox messages
  NotificationInbox get inbox {
    _inboxInstance ??= NotificationInbox(platform: this);
    return _inboxInstance!;
  }

  void dismissMessage() {
    throw UnimplementedError('dismissMessage() has not been implemented.');
  }

  /// Holds queued popups, including one still loading, until
  /// [resumeMessageDisplay] is called or the app's process ends.
  ///
  /// Doesn't close a popup that is already open. Inline messages and the inbox
  /// are not affected.
  ///
  /// Does nothing before `CustomerIO.initialize`. To start with popups paused,
  /// set `messageDisplayPaused` on `InAppConfig`.
  void pauseMessageDisplay() {
    throw UnimplementedError('pauseMessageDisplay() has not been implemented.');
  }

  /// Lets popups show again and checks the queue against the current screen.
  ///
  /// Does nothing before `CustomerIO.initialize`.
  void resumeMessageDisplay() {
    throw UnimplementedError(
        'resumeMessageDisplay() has not been implemented.');
  }

  /// Overrides the color scheme used to render in-app messages.
  ///
  /// Takes effect immediately: messages already on screen — inline views
  /// included — are re-themed in place, so this can be called whenever the
  /// app's appearance setting changes rather than only before a message is
  /// shown.
  ///
  /// Passing [CioColorScheme.auto] returns to following the device appearance.
  void setColorScheme(CioColorScheme colorScheme) {
    throw UnimplementedError('setColorScheme() has not been implemented.');
  }

  StreamSubscription subscribeToEventsListener(
      void Function(InAppEvent) onEvent) {
    throw UnimplementedError(
        'subscribeToEventsListener() has not been implemented.');
  }

  /// Registers a global [InboxEventListener] notified of Visual Notification
  /// Inbox events, or clears it when [listener] is `null`.
  ///
  /// While a listener is registered the Flutter host owns inbox action
  /// navigation (the SDK suppresses its default handling). See
  /// [InboxEventListener] for details.
  void setInboxEventListener(InboxEventListener? listener) {
    throw UnimplementedError(
        'setInboxEventListener() has not been implemented.');
  }

  Future<List<InboxMessage>> getMessages({String? topic}) {
    throw UnimplementedError('getMessages() has not been implemented.');
  }

  Stream<List<InboxMessage>> messages({String? topic}) {
    throw UnimplementedError('messages() has not been implemented.');
  }

  Future<int> getInboxTotalCount({String? topic}) {
    throw UnimplementedError('getInboxTotalCount() has not been implemented.');
  }

  Future<int> getInboxUnopenedCount({String? topic}) {
    throw UnimplementedError(
        'getInboxUnopenedCount() has not been implemented.');
  }

  Stream<int> inboxUnopenedCount({String? topic}) {
    throw UnimplementedError('inboxUnopenedCount() has not been implemented.');
  }

  Future<void> markAllInboxMessagesOpened({String? topic}) {
    throw UnimplementedError(
        'markAllInboxMessagesOpened() has not been implemented.');
  }

  void markInboxMessageOpened({required InboxMessage message}) {
    throw UnimplementedError(
        'markInboxMessageOpened() has not been implemented.');
  }

  void markInboxMessageUnopened({required InboxMessage message}) {
    throw UnimplementedError(
        'markInboxMessageUnopened() has not been implemented.');
  }

  void markInboxMessageDeleted({required InboxMessage message}) {
    throw UnimplementedError(
        'markInboxMessageDeleted() has not been implemented.');
  }

  void trackInboxMessageClicked(
      {required InboxMessage message, String? actionName}) {
    throw UnimplementedError(
        'trackInboxMessageClicked() has not been implemented.');
  }
}

import 'inbox_message.dart';
import 'platform_interface.dart';

/// Manages inbox messages for the current user.
///
/// Inbox messages are persistent messages that users can view, mark as read/unread, and delete.
/// Messages are automatically fetched and kept in sync for identified users.
class NotificationInbox {
  final CustomerIOMessagingInAppPlatform _platform;

  NotificationInbox({CustomerIOMessagingInAppPlatform? platform})
    : _platform = platform ?? CustomerIOMessagingInAppPlatform.instance;

  /// Retrieves inbox messages asynchronously.
  ///
  /// @param topic Optional topic filter. If provided, only messages
  ///              that have this topic in their topics list are returned.
  ///              If null, all messages are returned.
  /// @return Future that resolves to a list of inbox messages
  Future<List<InboxMessage>> getMessages({String? topic}) {
    return _platform.getMessages(topic: topic);
  }

  /// Returns a stream that emits inbox messages whenever they change.
  ///
  /// The stream immediately emits the current messages when subscribed,
  /// then emits again whenever messages are added, updated, or removed.
  ///
  /// Usage: `inbox.messages().listen((messages) { ... })`
  ///
  /// @param topic Optional topic filter. If provided, stream only emits messages
  ///              that have this topic in their topics list. If null, all messages are emitted.
  /// @return Stream of inbox messages
  Stream<List<InboxMessage>> messages({String? topic}) {
    return _platform.messages(topic: topic);
  }

  /// Returns how many inbox messages the current user has.
  ///
  /// Reads the messages already on the device and never calls the server.
  /// Counts the messages [getMessages] returns for the same [topic], leaving
  /// out any whose [InboxMessage.expiry] has passed.
  ///
  /// @param topic Optional topic filter, matched the same way as [getMessages]
  ///              (case-insensitive). If null, all messages are counted.
  /// @return Future that resolves to the number of messages
  Future<int> getTotalCount({String? topic}) {
    return _platform.getInboxTotalCount(topic: topic);
  }

  /// Returns how many of the current user's inbox messages are unopened.
  ///
  /// Reads the messages already on the device and never calls the server.
  /// Counts the messages [getMessages] returns for the same [topic] whose
  /// [InboxMessage.opened] is false, leaving out any whose
  /// [InboxMessage.expiry] has passed. Use it to set an app
  /// icon or tab badge once; to keep a badge current, listen to
  /// [unopenedCount] instead.
  ///
  /// @param topic Optional topic filter, matched the same way as [getMessages]
  ///              (case-insensitive). If null, all messages are counted.
  /// @return Future that resolves to the number of unopened messages
  Future<int> getUnopenedCount({String? topic}) {
    return _platform.getInboxUnopenedCount(topic: topic);
  }

  /// Returns a stream of the number of unopened inbox messages, for example to
  /// drive an app icon or tab badge.
  ///
  /// Each listener first receives the current count, then a new count only
  /// when it changes, including 0 when the user logs out or the SDK is reset.
  /// Every count equals what [getUnopenedCount] returns for the same [topic],
  /// so expired messages are left out. A message expiring is not an inbox
  /// change on its own, so the count catches up at the next change; listen
  /// again (for example when the app comes to the foreground) for a fresh
  /// value.
  /// The stream can be listened to more than once; cancel the subscription
  /// when it is no longer needed.
  ///
  /// If the SDK is not initialized when a listener starts, the stream closes
  /// without emitting.
  ///
  /// Usage: `inbox.unopenedCount().listen((count) { ... })`
  ///
  /// @param topic Optional topic filter, matched the same way as [getMessages]
  ///              (case-insensitive). If null, all messages are counted.
  /// @return Stream of unopened message counts
  Stream<int> unopenedCount({String? topic}) {
    return _platform.inboxUnopenedCount(topic: topic);
  }

  /// Marks every unopened inbox message as opened/read.
  ///
  /// Acts on the messages [getUnopenedCount] counts, so expired messages are
  /// left as they are.
  ///
  /// Each message is marked the same way as [markMessageOpened], so each one
  /// is synced with the server and tracks its own opened metric. Messages that
  /// are already opened are left alone. Local state is updated by the time the
  /// returned future completes, so [getUnopenedCount] read afterwards is
  /// current; the server calls finish in the background.
  ///
  /// If the user changes (logout, reset or a new identify) while messages are
  /// being marked, the SDK stops so no message is marked for another user.
  /// Messages it already marked stay marked.
  ///
  /// @param topic Optional topic filter, matched the same way as [getMessages]
  ///              (case-insensitive). If null, all unopened messages are marked.
  /// @return Future that completes once local state is updated
  Future<void> markAllMessagesOpened({String? topic}) {
    return _platform.markAllInboxMessagesOpened(topic: topic);
  }

  /// Marks an inbox message as opened/read.
  /// Updates local state immediately and syncs with the server.
  ///
  /// @param message The inbox message to mark as opened
  void markMessageOpened(InboxMessage message) {
    _platform.markInboxMessageOpened(message: message);
  }

  /// Marks an inbox message as unopened/unread.
  /// Updates local state immediately and syncs with the server.
  ///
  /// @param message The inbox message to mark as unopened
  void markMessageUnopened(InboxMessage message) {
    _platform.markInboxMessageUnopened(message: message);
  }

  /// Marks an inbox message as deleted.
  /// Removes the message from local state and syncs with the server.
  ///
  /// @param message The inbox message to mark as deleted
  void markMessageDeleted(InboxMessage message) {
    _platform.markInboxMessageDeleted(message: message);
  }

  /// Tracks a click event for an inbox message.
  /// Sends metric event to data pipelines to track message interaction.
  ///
  /// @param message The inbox message that was clicked
  /// @param actionName Optional name of the action clicked (e.g., "view_details", "dismiss")
  void trackMessageClicked(InboxMessage message, {String? actionName}) {
    _platform.trackInboxMessageClicked(
      message: message,
      actionName: actionName,
    );
  }
}

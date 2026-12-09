import 'dart:async';

import 'package:customer_io/messaging_in_app/method_channel.dart';
import 'package:customer_io/messaging_in_app/notification_inbox.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'customer_io_messaging_in_app';

  late CustomerIOMessagingInAppMethodChannel platform;
  late NotificationInbox inbox;
  late List<MethodCall> nativeCalls;
  // What the mock native side returns (or throws) for each method.
  late Map<String, Object? Function(MethodCall)> nativeResponses;

  Future<void> simulateNativeCall(String method, Object? arguments) {
    return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (data) {},
        );
  }

  Future<void> emitCount(int subscriptionId, int count) => simulateNativeCall(
    'inboxUnopenedCountChanged',
    {'subscriptionId': subscriptionId, 'count': count},
  );

  List<MethodCall> callsTo(String method) =>
      nativeCalls.where((c) => c.method == method).toList();

  setUp(() {
    nativeCalls = [];
    nativeResponses = {};
    platform = CustomerIOMessagingInAppMethodChannel();
    inbox = NotificationInbox(platform: platform);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform.methodChannel, (call) async {
          nativeCalls.add(call);
          return nativeResponses[call.method]?.call(call);
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform.methodChannel, null);
  });

  group('getTotalCount', () {
    test(
      'returns the native count and passes no topic when none is given',
      () async {
        nativeResponses['getInboxTotalCount'] = (_) => 7;

        expect(await inbox.getTotalCount(), 7);
        expect(callsTo('getInboxTotalCount').single.arguments, isNull);
      },
    );

    test('passes the topic', () async {
      nativeResponses['getInboxTotalCount'] = (_) => 2;

      expect(await inbox.getTotalCount(topic: 'Promo'), 2);
      expect(callsTo('getInboxTotalCount').single.arguments, {
        'topic': 'Promo',
      });
    });

    test('throws when the inbox is not available', () async {
      nativeResponses['getInboxTotalCount'] = (_) =>
          throw PlatformException(code: 'INBOX_NOT_AVAILABLE');

      await expectLater(
        inbox.getTotalCount(),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('getUnopenedCount', () {
    test('returns the native count for the topic', () async {
      nativeResponses['getInboxUnopenedCount'] = (_) => 3;

      expect(await inbox.getUnopenedCount(topic: 'news'), 3);
      expect(callsTo('getInboxUnopenedCount').single.arguments, {
        'topic': 'news',
      });
    });

    test('passes no topic when none is given', () async {
      nativeResponses['getInboxUnopenedCount'] = (_) => 0;

      expect(await inbox.getUnopenedCount(), 0);
      expect(callsTo('getInboxUnopenedCount').single.arguments, isNull);
    });

    test('throws when the inbox is not available', () async {
      nativeResponses['getInboxUnopenedCount'] = (_) =>
          throw PlatformException(code: 'INBOX_NOT_AVAILABLE');

      await expectLater(
        inbox.getUnopenedCount(),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('markAllMessagesOpened', () {
    test(
      'calls native with the topic and completes after native returns',
      () async {
        final nativeDone = Completer<void>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platform.methodChannel, (call) async {
              nativeCalls.add(call);
              await nativeDone.future;
              return true;
            });

        var completed = false;
        final future = inbox
            .markAllMessagesOpened(topic: 'promo')
            .then((_) => completed = true);
        await pumpEventQueue();
        expect(completed, isFalse);

        nativeDone.complete();
        await future;
        expect(completed, isTrue);
        expect(callsTo('markAllInboxMessagesOpened').single.arguments, {
          'topic': 'promo',
        });
      },
    );

    test('passes no topic when none is given', () async {
      await inbox.markAllMessagesOpened();

      expect(callsTo('markAllInboxMessagesOpened').single.arguments, isNull);
    });

    test('throws when the inbox is not available', () async {
      nativeResponses['markAllInboxMessagesOpened'] = (_) =>
          throw PlatformException(code: 'INBOX_NOT_AVAILABLE');

      await expectLater(
        inbox.markAllMessagesOpened(),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('unopenedCount stream', () {
    test(
      'subscribes natively with a subscription ID and topic on listen',
      () async {
        final stream = inbox.unopenedCount(topic: 'promo');
        await pumpEventQueue();
        expect(
          callsTo('subscribeToInboxUnopenedCount'),
          isEmpty,
          reason: 'nothing is subscribed until someone listens',
        );

        final subscription = stream.listen((_) {});
        await pumpEventQueue();

        final args =
            callsTo('subscribeToInboxUnopenedCount').single.arguments
                as Map<Object?, Object?>;
        expect(args['topic'], 'promo');
        expect(args['subscriptionId'], isA<int>());
        await subscription.cancel();
      },
    );

    test('omits the topic when none is given', () async {
      final subscription = inbox.unopenedCount().listen((_) {});
      await pumpEventQueue();

      final args =
          callsTo('subscribeToInboxUnopenedCount').single.arguments
              as Map<Object?, Object?>;
      expect(args.containsKey('topic'), isFalse);
      await subscription.cancel();
    });

    test('delivers the counts native sends for its subscription', () async {
      final counts = <int>[];
      final subscription = inbox.unopenedCount().listen(counts.add);
      await pumpEventQueue();
      final id =
          (callsTo('subscribeToInboxUnopenedCount').single.arguments
                  as Map)['subscriptionId']
              as int;

      await emitCount(id, 3);
      await emitCount(id, 1);
      await emitCount(id, 0);
      await pumpEventQueue();

      expect(counts, [3, 1, 0]);
      await subscription.cancel();
    });

    test(
      'each listener gets its own native subscription and only its counts',
      () async {
        final stream = inbox.unopenedCount();
        final first = <int>[];
        final second = <int>[];
        final subA = stream.listen(first.add);
        final subB = inbox.unopenedCount(topic: 'promo').listen(second.add);
        await pumpEventQueue();

        final subscribes = callsTo(
          'subscribeToInboxUnopenedCount',
        ).map((c) => c.arguments as Map).toList();
        expect(subscribes, hasLength(2));
        final idA = subscribes[0]['subscriptionId'] as int;
        final idB = subscribes[1]['subscriptionId'] as int;
        expect(idA, isNot(idB));

        await emitCount(idA, 5);
        await emitCount(idB, 2);
        await pumpEventQueue();

        expect(first, [5]);
        expect(second, [2]);
        await subA.cancel();
        await subB.cancel();
      },
    );

    test('a late listener on the same stream gets its own current count '
        'without disturbing the first listener', () async {
      final stream = inbox.unopenedCount();
      final first = <int>[];
      final subA = stream.listen(first.add);
      await pumpEventQueue();
      final idA =
          (callsTo('subscribeToInboxUnopenedCount').single.arguments
                  as Map)['subscriptionId']
              as int;
      await emitCount(idA, 3);

      final late = <int>[];
      final subB = stream.listen(late.add);
      await pumpEventQueue();
      final idB =
          (callsTo('subscribeToInboxUnopenedCount').last.arguments
                  as Map)['subscriptionId']
              as int;
      expect(idB, isNot(idA));
      // Native answers a new subscription with the current count.
      await emitCount(idB, 3);
      await pumpEventQueue();

      expect(late, [3]);
      expect(first, [3], reason: 'the first listener gets no repeat');
      await subA.cancel();
      await subB.cancel();
    });

    test(
      'cancel unsubscribes natively and drops counts still in flight',
      () async {
        final counts = <int>[];
        final subscription = inbox.unopenedCount().listen(counts.add);
        await pumpEventQueue();
        final id =
            (callsTo('subscribeToInboxUnopenedCount').single.arguments
                    as Map)['subscriptionId']
                as int;

        await subscription.cancel();
        await pumpEventQueue();
        await emitCount(id, 4);
        await pumpEventQueue();

        expect(counts, isEmpty);
        expect(callsTo('unsubscribeFromInboxUnopenedCount').single.arguments, {
          'subscriptionId': id,
        });
      },
    );

    test(
      'closes without emitting when the native subscription fails',
      () async {
        nativeResponses['subscribeToInboxUnopenedCount'] = (_) =>
            throw PlatformException(code: 'INBOX_NOT_AVAILABLE');

        final counts = <int>[];
        final done = Completer<void>();
        inbox.unopenedCount().listen(
          counts.add,
          onDone: done.complete,
          onError: (_) => fail('no error expected'),
        );

        await done.future.timeout(const Duration(seconds: 1));
        expect(counts, isEmpty);
        expect(
          callsTo('unsubscribeFromInboxUnopenedCount'),
          isEmpty,
          reason: 'native never registered it, so there is nothing to remove',
        );
      },
    );

    test('ignores malformed count events', () async {
      final counts = <int>[];
      final subscription = inbox.unopenedCount().listen(counts.add);
      await pumpEventQueue();
      final id =
          (callsTo('subscribeToInboxUnopenedCount').single.arguments
                  as Map)['subscriptionId']
              as int;

      await simulateNativeCall('inboxUnopenedCountChanged', {
        'subscriptionId': id,
      });
      await simulateNativeCall('inboxUnopenedCountChanged', {'count': 2});
      await pumpEventQueue();

      expect(counts, isEmpty);
      await subscription.cancel();
    });
  });
}

import 'package:customer_io/config/in_app_config.dart';
import 'package:customer_io/messaging_in_app/method_channel.dart';
import 'package:flutter_test/flutter_test.dart';

/// Covers the Dart half of pausing popups. The key and method names are spelled out rather than
/// taken from the constants, because both native bridges match these exact strings.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('InAppConfig', () {
    test('serializes messageDisplayPaused under the key native reads', () {
      expect(InAppConfig(messageDisplayPaused: true).toMap(),
          {'messageDisplayPaused': true});
      expect(InAppConfig(messageDisplayPaused: false).toMap(),
          {'messageDisplayPaused': false});
    });

    test('omits messageDisplayPaused when unset', () {
      expect(InAppConfig().toMap(), isEmpty);
    });
  });

  group('message display', () {
    late CustomerIOMessagingInAppMethodChannel platform;
    late List<String> nativeCalls;

    setUp(() {
      nativeCalls = [];
      platform = CustomerIOMessagingInAppMethodChannel();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platform.methodChannel, (call) async {
        nativeCalls.add(call.method);
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platform.methodChannel, null);
    });

    test('pauses and resumes on native', () {
      platform.pauseMessageDisplay();
      platform.resumeMessageDisplay();

      expect(nativeCalls, ['pauseMessageDisplay', 'resumeMessageDisplay']);
    });
  });
}

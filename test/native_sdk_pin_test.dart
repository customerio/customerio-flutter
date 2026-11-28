import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// One plugin version must resolve one customerio-ios version in both iOS install paths: the podspecs read
// `native_sdk_version` from pubspec.yaml, and ios/customer_io/Package.swift carries the same version as a literal.
void main() {
  final Directory repository = Directory.current;

  String read(String path) => File('${repository.path}/$path').readAsStringSync();

  String nativeSdkVersion() {
    final Match? match =
        RegExp(r'^\s*native_sdk_version:\s*(\S+)\s*$', multiLine: true).firstMatch(read('pubspec.yaml'));
    expect(match, isNotNull, reason: 'pubspec.yaml has no native_sdk_version');
    return match!.group(1)!;
  }

  test('Package.swift pins customerio-ios to pubspec.yaml native_sdk_version', () {
    final Match? match = RegExp(r'customerio-ios\.git",\s*exact:\s*"([^"]+)"')
        .firstMatch(read('ios/customer_io/Package.swift'));
    expect(match, isNotNull, reason: 'Package.swift has no exact customerio-ios requirement');
    expect(match!.group(1), nativeSdkVersion(),
        reason: 'Set the same version in pubspec.yaml (native_sdk_version) and ios/customer_io/Package.swift');
  });

  test('the podspecs take the version from pubspec.yaml and install no Customer.io pod', () {
    for (final String podspec in <String>['ios/customer_io.podspec', 'ios/customer_io_richpush.podspec']) {
      final String content = read(podspec);
      expect(content, contains("['native_sdk_version']"), reason: '$podspec must read native_sdk_version');
      expect(content, isNot(contains(nativeSdkVersion())), reason: '$podspec must not hardcode the version');
      expect(RegExp(r'''dependency\s+["'](CustomerIO|CioFirebaseWrapper)''').hasMatch(content), isFalse,
          reason: '$podspec must not depend on customerio-ios CocoaPods pods');
    }
  });
}

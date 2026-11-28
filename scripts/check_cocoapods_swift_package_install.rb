# frozen_string_literal: true

# Checks an app's `pod install` result for the CocoaPods path: no customerio-ios CocoaPods pod was installed, and the
# customer_io and customer_io_richpush pods' Xcode targets link customerio-ios's Swift package at pubspec.yaml's
# native_sdk_version.
# Usage: ruby scripts/check_cocoapods_swift_package_install.rb <app>/ios

require 'xcodeproj'
require_relative '../ios/cocoapods_swift_packages'

ios = File.expand_path(ARGV.fetch(0) { abort "usage: #{$PROGRAM_NAME} <app>/ios" })
repo = File.expand_path('..', __dir__)
version = File.read(File.join(repo, 'pubspec.yaml'))[/^\s*native_sdk_version:\s*(\S+)/, 1] or abort 'no native_sdk_version'
url = CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL
failures = []

lock = File.read(File.join(ios, 'Podfile.lock'))
pods = lock[/^PODS:\n(.*?)\n\n/m, 1].to_s.lines.grep(/^  - /).map { |l| l[/^  - "?([^ (":]+)/, 1] }.uniq
trunk = pods.map { |p| p.split('/').first }.uniq.grep(CustomerIO::SwiftPackages::TRUNK_POD)
failures << "customerio-ios CocoaPods pods installed: #{trunk.join(', ')}" unless trunk.empty?
subspecs = pods.select { |p| p.start_with?('customer_io/') }.map { |p| p.split('/', 2)[1] }

expected = { 'customer_io' => %w[CioFirebaseWrapper DataPipelines MessagingInApp MessagingInbox MessagingPushFCM] }
expected['customer_io'] += %w[Location] if subspecs.include?('location') || subspecs.include?('geofence')
expected['customer_io'] += %w[LocationGeofence] if subspecs.include?('geofence')
expected['customer_io'] += %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates] if subspecs.include?('liveactivities')
expected['customer_io_richpush'] = %w[MessagingPushFCM] if pods.any? { |p| p.start_with?('customer_io_richpush') }

projects = Dir.glob(File.join(ios, 'Pods', '*.xcodeproj')).map { |path| Xcodeproj::Project.open(path) }
expected.each do |pod, products|
  target = projects.flat_map(&:targets).find { |t| t.name == pod }
  unless target.respond_to?(:package_product_dependencies)
    failures << "#{pod}: no Xcode target with package dependencies in the Pods project"
    next
  end
  linked = target.package_product_dependencies.select { |d| d.package&.repositoryURL == url }
  actual = linked.map(&:product_name).sort
  failures << "#{pod}: links #{actual.inspect}, expected #{products.sort.inspect}" unless actual == products.sort
  requirements = linked.map { |d| d.package.requirement }.uniq
  unless requirements == [{ 'kind' => 'exactVersion', 'version' => version }]
    failures << "#{pod}: customerio-ios requirement #{requirements.inspect}, expected exactly #{version}"
  end
  puts "#{pod}: #{actual.join(', ')} (customerio-ios #{version})"
end

abort "FAILED\n- #{failures.join("\n- ")}" unless failures.empty?
puts 'OK: no customerio-ios CocoaPods pods; Swift package linked at native_sdk_version'

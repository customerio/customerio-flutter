# frozen_string_literal: true

# Unit tests for ios/cocoapods_swift_packages.rb against real Xcodeproj projects and stubbed CocoaPods targets, plus
# the two podspecs evaluated by CocoaPods.
# Usage: ruby scripts/test_cocoapods_swift_packages.rb (needs the xcodeproj gem; the podspec tests also need cocoapods,
# skipped without it). CI runs it with the CocoaPods sample's Gemfile, which pins a minitest that CocoaPods accepts.

require 'fileutils'
require 'json'
require 'securerandom'
require 'tmpdir'
require 'minitest/autorun'
require 'minitest/mock'
require 'xcodeproj'
begin
  require 'cocoapods'
  COCOAPODS_LOADED = true
rescue LoadError, Gem::LoadError
  COCOAPODS_LOADED = false
  # The module only needs these from CocoaPods.
  module Pod
    class Informative < StandardError; end

    module UI
      def self.warnings
        @warnings ||= []
      end

      def self.warn(message)
        warnings << message
      end

      def self.message(*); end
    end
  end
end
require_relative '../ios/cocoapods_swift_packages'

# A stand-in for customerio-reactnative's ios/cocoapods_swift_packages.rb, which defines CustomerIO::SwiftPackages with
# the same shape: one `pod install` can load both plugins (a native host embedding a Flutter module and React Native).
module CustomerIO
  module SwiftPackages
    @registrations = {}

    class << self
      attr_reader :registrations

      def register(spec, version:, products:, subspecs: {})
        @registrations[spec.name] = { version: version, products: products, subspecs: subspecs }
        ::Pod::Installer.prepend(InstallerHook) unless ::Pod::Installer.ancestors.include?(InstallerHook)
      end

      def refuse_unsupported_pods!(installer)
        installer.calls << :react_native_validate
      end

      def apply!(installer)
        installer.calls << :react_native_post_install
      end
    end

    module InstallerHook
      private

      def validate_targets
        CustomerIO::SwiftPackages.refuse_unsupported_pods!(self)
        super
      end

      def run_podfile_post_install_hooks
        super
        CustomerIO::SwiftPackages.apply!(self)
      end
    end
  end
end

class CocoaPodsSwiftPackagesTest < Minitest::Test
  REPO_ROOT = File.expand_path('..', __dir__)
  URL = CustomerIOFlutter::SwiftPackages::CUSTOMERIO_IOS_URL
  # What a plain `pod 'customer_io'` links: the root plus the default `nopush` subspec.
  BASE_PRODUCTS = %w[DataPipelines MessagingInApp MessagingInbox MessagingPush].freeze
  FCM_PRODUCTS = %w[CioFirebaseWrapper MessagingPushFCM].freeze

  Spec = Struct.new(:name)
  PodTarget = Struct.new(:pod_name, :label, :specs, :product_module_name, :static, :dependencies, :sources) do
    def build_as_static_library?
      static
    end

    def should_build?
      sources
    end

    def recursive_dependent_targets
      Array(dependencies).flat_map { |t| [t] + t.recursive_dependent_targets }
    end

    # With generate_multiple_pod_projects, each pod gets a project named after it.
    def project_name
      pod_name
    end
  end
  InstallationResult = Struct.new(:native_target)
  InstallationResults = Struct.new(:pod_target_installation_results)
  Config = Struct.new(:installation_root)
  Sandbox = Struct.new(:target_support_files_root, :plugin_dir) do
    def pod_dir(_name)
      Pathname.new(plugin_dir)
    end

    def root
      Pathname.new(target_support_files_root).dirname
    end

    def pod_target_project_path(name)
      root + "#{name}.xcodeproj"
    end
  end
  Options = Struct.new(:skip_pods_project_generation, :incremental_installation) do
    def skip_pods_project_generation?
      skip_pods_project_generation
    end
  end
  Podfile = Struct.new(:installation_options)
  Installer = Struct.new(:pod_targets, :pods_project, :pod_target_subprojects, :target_installation_results,
                         :generated_pod_targets, :config, :sandbox, :podfile, :clean_install, :aggregate_targets)
  # A Podfile target block: the app's own Xcode targets it integrates, and every pod they get.
  AggregateTarget = Struct.new(:user_targets, :pod_targets)

  PLUGIN = {
    version: '5.3.2',
    products: %w[DataPipelines MessagingInApp MessagingInbox],
    subspecs: {
      'nopush' => %w[MessagingPush],
      'fcm' => %w[MessagingPushFCM CioFirebaseWrapper],
      'fcm-core' => %w[MessagingPushFCM CioFirebaseWrapper],
      'location' => %w[Location],
      'geofence' => %w[Location LocationGeofence],
      'liveactivities' => %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates],
    },
  }.freeze
  RICH_PUSH = { version: '5.3.2', products: [], subspecs: { 'fcm' => %w[MessagingPushFCM] } }.freeze

  def setup
    @dir = Dir.mktmpdir
    @ios = File.join(@dir, 'ios')
    FileUtils.mkdir_p(@ios)
    registrations.clear
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def registrations
    CustomerIOFlutter::SwiftPackages.registrations
  end

  def project(name = 'Pods')
    Xcodeproj::Project.new(File.join(@dir, "#{name}.xcodeproj"))
  end

  def library(project, name)
    project.new_target(:static_library, name, :ios, '15.0')
  end

  def framework(project, name)
    project.new_target(:framework, name, :ios, '15.0')
  end

  # The plugin pod comes from `<app>/ios/.symlinks/plugins/customer_io/ios`, as Flutter's podhelper links it.
  def installer(pod_targets, pods_project, subprojects: [], results: nil, generated: nil, plugin_dir: nil,
                skip_generation: false, incremental: false, aggregates: [])
    plugin_dir ||= File.join(@ios, '.symlinks', 'plugins', 'customer_io', 'ios')
    Installer.new(pod_targets, pods_project, subprojects, results && InstallationResults.new(results), generated,
                  Config.new(@ios), Sandbox.new(File.join(@ios, 'Pods', 'Target Support Files'), plugin_dir),
                  Podfile.new(Options.new(skip_generation, incremental)), nil, aggregates)
  end

  # The project the last install generated, at Pods/<name>.xcodeproj: one static target per label, built into the
  # shared folder (flattened) or into its own.
  def last_generated_project(name, flattened_by_label)
    pods = Xcodeproj::Project.new(File.join(@ios, 'Pods', "#{name}.xcodeproj"))
    flattened_by_label.each do |label, flattened|
      target = library(pods, label)
      next unless flattened

      target.build_configurations.each { |c| c.build_settings['CONFIGURATION_BUILD_DIR'] = '${PODS_CONFIGURATION_BUILD_DIR}' }
    end
    pods.save
  end

  # Writes `Pods/Target Support Files/<name>/<name>.release.xcconfig` and returns its path.
  def xcconfig(name, content)
    path = File.join(@ios, 'Pods', 'Target Support Files', name, "#{name}.release.xcconfig")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  # customer_io's sources are in its root spec, which CocoaPods leaves out when only subspecs are named;
  # customer_io_richpush's are in its `fcm` subspec.
  def pod_target(label, specs = %w[customer_io customer_io/nopush], pod_name: 'customer_io', static: true, dependencies: [])
    sources = pod_name != 'customer_io' || specs.include?('customer_io')
    PodTarget.new(pod_name, label, specs.map { |s| Spec.new(s) }, pod_name, static, dependencies, sources)
  end

  def packages(target)
    target.package_product_dependencies.group_by { |d| d.package.repositoryURL }
          .transform_values { |deps| deps.map(&:product_name).sort }
  end

  def write_plugins_dependencies(content, project = @dir)
    FileUtils.mkdir_p(project)
    File.write(File.join(project, '.flutter-plugins-dependencies'), content)
  end

  # Wiring

  def test_links_products_and_builds_a_static_library_into_the_shared_products_folder
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    old_flag = '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customer_io/customer_io.modulemap"'
    app = xcconfig('Pods-Runner', "OTHER_SWIFT_FLAGS = $(inherited) -Xcc #{old_flag}\n")
    # A pod that imports the plugin, as Flutter's FlutterPluginRegistrant does in an add-to-app host.
    dependent = xcconfig('FlutterPluginRegistrant', "OTHER_CFLAGS = $(inherited) #{old_flag}\n")
    untouched = xcconfig('Flutter', "OTHER_LDFLAGS = $(inherited) -framework Flutter\n")
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))

    assert_equal({ URL => BASE_PRODUCTS }, packages(target))
    package = pods.root_object.package_references.first
    assert_equal({ 'kind' => 'exactVersion', 'version' => '5.3.2' }, package.requirement)
    assert_equal ['${PODS_CONFIGURATION_BUILD_DIR}'],
                 target.build_configurations.map { |c| c.build_settings['CONFIGURATION_BUILD_DIR'] }.uniq
    new_flag = '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customer_io.modulemap"'
    assert_equal "OTHER_SWIFT_FLAGS = $(inherited) -Xcc #{new_flag}\n", File.read(app)
    assert_equal "OTHER_CFLAGS = $(inherited) #{new_flag}\n", File.read(dependent)
    assert_equal "OTHER_LDFLAGS = $(inherited) -framework Flutter\n", File.read(untouched)
  end

  # Dir.glob reads [ and ] as a pattern, so a project folder such as "App [x]" must still get its module map paths
  # rewritten.
  def test_module_map_paths_are_rewritten_under_a_project_path_with_brackets
    @ios = File.join(@dir, 'App [x]', 'ios')
    registrations['customer_io'] = PLUGIN
    pods = project
    library(pods, 'customer_io')
    app = xcconfig('Pods-Runner', "OTHER_CFLAGS = -fmodule-map-file=\"${PODS_CONFIGURATION_BUILD_DIR}/customer_io/customer_io.modulemap\"\n")
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal "OTHER_CFLAGS = -fmodule-map-file=\"${PODS_CONFIGURATION_BUILD_DIR}/customer_io.modulemap\"\n", File.read(app)
  end

  # `flutter build ios` passes BUILD_DIR without SYMROOT; Swift packages build under BUILD_DIR.
  def test_a_framework_gets_the_build_dir_products_folder_on_its_swift_search_path
    registrations['customer_io'] = PLUGIN
    pods = project
    target = framework(pods, 'customer_io')
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io', static: false)], pods))
    target.build_configurations.each do |config|
      assert_equal ['$(inherited)', '${PODS_CONFIGURATION_BUILD_DIR}'], config.build_settings['SWIFT_INCLUDE_PATHS']
      assert_nil config.build_settings['CONFIGURATION_BUILD_DIR']
    end
    refute_includes CustomerIOFlutter::SwiftPackages::SEARCH_PATH, 'SYMROOT'
  end

  def test_subspecs_add_their_products
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    specs = %w[customer_io customer_io/nopush customer_io/fcm customer_io/geofence customer_io/liveactivities]
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io', specs)], pods))
    expected = (BASE_PRODUCTS + FCM_PRODUCTS + %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates
                                                  Location LocationGeofence]).sort
    assert_equal({ URL => expected }, packages(target))
  end

  def test_fcm_core_links_fcm_like_fcm
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io', %w[customer_io customer_io/nopush customer_io/fcm-core])], pods))
    assert_equal({ URL => (BASE_PRODUCTS + FCM_PRODUCTS).sort }, packages(target))
  end

  def test_rerunning_without_a_subspec_removes_what_it_added
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    specs = %w[customer_io customer_io/nopush customer_io/fcm customer_io/location]
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io', specs)], pods))
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal({ URL => BASE_PRODUCTS }, packages(target))
    assert_equal [URL], pods.root_object.package_references.map(&:repositoryURL)
  end

  def test_a_new_pin_updates_the_existing_package_reference
    pods = project
    target = library(pods, 'customer_io')
    registrations['customer_io'] = PLUGIN.merge(version: '5.3.1')
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    registrations['customer_io'] = PLUGIN
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal 1, pods.root_object.package_references.size
    assert_equal '5.3.2', pods.root_object.package_references.first.requirement['version']
    assert_equal({ URL => BASE_PRODUCTS }, packages(target))
  end

  def test_each_variant_gets_the_products_of_its_own_subspecs
    registrations['customer_io'] = PLUGIN
    pods = project
    plain = library(pods, 'customer_io-library')
    with_location = framework(pods, 'customer_io-framework')
    targets = [pod_target('customer_io-library'),
               pod_target('customer_io-framework', %w[customer_io customer_io/nopush customer_io/location],
                          static: false)]
    CustomerIOFlutter::SwiftPackages.apply!(installer(targets, pods))
    assert_equal BASE_PRODUCTS, packages(plain)[URL]
    assert_equal (BASE_PRODUCTS + %w[Location]).sort, packages(with_location)[URL]
  end

  def test_two_static_variants_keep_their_own_folders
    registrations['customer_io'] = PLUGIN
    pods = project
    location = library(pods, 'customer_io-location')
    live = library(pods, 'customer_io-live')
    targets = [pod_target('customer_io-location', %w[customer_io customer_io/location]),
               pod_target('customer_io-live', %w[customer_io customer_io/liveactivities])]
    content = "OTHER_SWIFT_FLAGS = -fmodule-map-file=\"${PODS_CONFIGURATION_BUILD_DIR}/customer_io-location/customer_io.modulemap\"\n"
    app = xcconfig('Pods-Runner', content)
    CustomerIOFlutter::SwiftPackages.apply!(installer(targets, pods))
    [location, live].each do |target|
      assert_nil target.build_configurations.first.build_settings['CONFIGURATION_BUILD_DIR']
      assert_includes target.build_configurations.first.build_settings['SWIFT_INCLUDE_PATHS'],
                      CustomerIOFlutter::SwiftPackages::SEARCH_PATH
    end
    assert_equal content, File.read(app)
    assert_includes packages(location)[URL], 'Location'
    assert_includes packages(live)[URL], 'LiveActivities_Templates'
  end

  def test_finds_targets_in_sub_projects_and_scoped_targets
    registrations['customer_io'] = PLUGIN
    pods = project
    sub = project('customer_io')
    static = library(sub, 'customer_io-library')
    dynamic = framework(sub, 'customer_io-framework')
    targets = [pod_target('customer_io-library'), pod_target('customer_io-framework', static: false)]
    CustomerIOFlutter::SwiftPackages.apply!(installer(targets, pods, subprojects: [sub]))
    [static, dynamic].each { |t| assert_equal BASE_PRODUCTS, packages(t)[URL] }
    assert_empty pods.root_object.package_references
    assert_equal 1, sub.root_object.package_references.size
  end

  # incremental_installation keeps targets whose spec didn't change, packages included.
  def test_a_target_cocoapods_kept_from_the_last_install_is_left_as_is
    registrations['customer_io'] = PLUGIN
    pods = project
    kept = library(pods, 'customer_io')
    app = xcconfig('Pods-Runner', "OTHER_CFLAGS = -fmodule-map-file=\"${PODS_CONFIGURATION_BUILD_DIR}/customer_io/customer_io.modulemap\"\n")
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods, generated: []))
    assert_empty kept.package_product_dependencies
    assert_includes File.read(app), '"${PODS_CONFIGURATION_BUILD_DIR}/customer_io.modulemap"'
  end

  def test_nothing_is_wired_when_cocoapods_skips_project_generation
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods, skip_generation: true))
    assert_empty target.package_product_dependencies
  end

  # An incremental generate_multiple_pod_projects install can regenerate a pod's sub-project and keep the main project.
  def test_a_regenerated_sub_project_is_wired_without_a_main_project
    registrations['customer_io'] = PLUGIN
    sub = project('customer_io')
    target = framework(sub, 'customer_io')
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io', static: false)], nil, subprojects: [sub]))
    assert_equal BASE_PRODUCTS, packages(target)[URL]
  end

  def test_uses_cocoapods_installation_results_when_present
    registrations['customer_io'] = PLUGIN
    elsewhere = library(project('Other'), 'customer_io')
    results = { 'customer_io' => InstallationResult.new(elsewhere) }
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], project, results: results))
    assert_equal BASE_PRODUCTS, packages(elsewhere)[URL]
  end

  def test_a_missing_or_sourceless_target_fails_with_a_message
    registrations['customer_io'] = PLUGIN
    error = assert_raises(Pod::Informative) do
      CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], project))
    end
    assert_match(/couldn't find the Xcode target `customer_io`/, error.message)
    assert_match(%r{customerio-flutter/issues}, error.message)

    pods = project
    pods.new_aggregate_target('customer_io')
    assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods)) }
  end

  def test_new_objects_never_reuse_an_id
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    taken = target.uuid
    ids = [taken, taken] + (1..9).map { |i| format('AAAAAAAAAAAAAAAAAAAAAAA%d', i) }
    pods.define_singleton_method(:generate_uuid) { ids.shift || SecureRandom.hex(12).upcase }
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal target, pods.objects_by_uuid[taken]
    assert_equal BASE_PRODUCTS.size, target.package_product_dependencies.size
  end

  def test_rich_push_links_the_fcm_push_product
    registrations['customer_io_richpush'] = RICH_PUSH
    pods = project
    target = framework(pods, 'customer_io_richpush')
    specs = %w[customer_io_richpush/fcm]
    targets = [pod_target('customer_io_richpush', specs, pod_name: 'customer_io_richpush', static: false)]
    CustomerIOFlutter::SwiftPackages.apply!(installer(targets, pods))
    assert_equal({ URL => %w[MessagingPushFCM] }, packages(target))
  end

  def test_the_app_and_extension_pods_share_one_package_reference
    registrations['customer_io'] = PLUGIN
    registrations['customer_io_richpush'] = RICH_PUSH
    pods = project
    app = framework(pods, 'customer_io')
    extension = framework(pods, 'customer_io_richpush')
    targets = [pod_target('customer_io', static: false),
               pod_target('customer_io_richpush', %w[customer_io_richpush/fcm], pod_name: 'customer_io_richpush',
                                                                               static: false)]
    CustomerIOFlutter::SwiftPackages.apply!(installer(targets, pods))
    assert_equal 1, pods.root_object.package_references.size
    assert_equal BASE_PRODUCTS, packages(app)[URL]
    assert_equal %w[MessagingPushFCM], packages(extension)[URL]
  end

  # FirebaseMessaging from both the Swift package and a pod

  # A target in the app's own project. Each firebase-ios-sdk product is linked the way Xcode adds one: a product
  # dependency of the target, and a build file in its Frameworks phase.
  def app_target(name, firebase_products = [])
    app = @app_project ||= Xcodeproj::Project.new(File.join(@ios, 'Runner.xcodeproj'))
    target = app.new_target(:application, name, :ios, '15.0')
    package = app.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
    package.repositoryURL = 'https://github.com/firebase/firebase-ios-sdk'
    firebase_products.each do |product|
      dependency = app.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
      dependency.package = package
      dependency.product_name = product
      target.package_product_dependencies << dependency
      target.frameworks_build_phase.add_file_reference(nil).product_ref = dependency
    end
    target
  end

  def firebase_messaging_warnings(aggregates)
    Pod::UI.warnings.clear
    CustomerIOFlutter::SwiftPackages.warn_about_duplicate_firebase_messaging(installer([], project, aggregates: aggregates))
    Pod::UI.warnings.map(&:to_s)
  end

  def test_warns_when_fcm_brings_the_firebase_messaging_pod_to_a_target_with_the_swift_package
    plugin = pod_target('customer_io', %w[customer_io customer_io/nopush customer_io/fcm])
    firebase = pod_target('FirebaseMessaging', %w[FirebaseMessaging], pod_name: 'FirebaseMessaging')
    warnings = firebase_messaging_warnings([AggregateTarget.new([app_target('Runner', %w[FirebaseMessaging])], [plugin, firebase])])
    assert_equal 1, warnings.size
    assert_includes warnings.first, 'Runner gets FirebaseMessaging twice'
    assert_includes warnings.first, 'change `customer_io/fcm` to `customer_io/fcm-core`'
    assert_includes warnings.first, 'doc/fcm-firebase-13.md'
  end

  # With `customer_io/fcm-core`, the pod comes from somewhere else, such as FlutterFire's firebase_messaging.
  def test_warns_when_another_pod_brings_the_firebase_messaging_pod_to_a_target_with_the_swift_package
    plugin = pod_target('customer_io', %w[customer_io customer_io/nopush customer_io/fcm-core])
    firebase = pod_target('FirebaseMessaging', %w[FirebaseMessaging], pod_name: 'FirebaseMessaging')
    warnings = firebase_messaging_warnings([AggregateTarget.new([app_target('Runner', %w[FirebaseMessaging])], [plugin, firebase])])
    assert_equal 1, warnings.size
    assert_includes warnings.first, 'Runner gets FirebaseMessaging twice'
    assert_includes warnings.first, 'remove the firebase-ios-sdk package from Runner'
    refute_includes warnings.first, 'customer_io/fcm'
  end

  # Each app target gets its own pods: FirebaseMessaging in one doesn't clash with the package in another.
  def test_stays_quiet_when_the_swift_package_and_the_firebase_messaging_pod_are_in_different_targets
    firebase = pod_target('FirebaseMessaging', %w[FirebaseMessaging], pod_name: 'FirebaseMessaging')
    with_package = AggregateTarget.new([app_target('Runner', %w[FirebaseMessaging])],
                                       [pod_target('customer_io', %w[customer_io customer_io/nopush customer_io/fcm-core])])
    with_pod = AggregateTarget.new([app_target('Other')],
                                   [pod_target('customer_io', %w[customer_io customer_io/nopush customer_io/fcm]), firebase])
    assert_empty firebase_messaging_warnings([with_package, with_pod])
  end

  # Refusals

  def test_refuses_customerio_ios_trunk_pods_and_says_what_replaces_them
    registrations['customer_io'] = PLUGIN
    pods = project
    library(pods, 'customer_io')
    targets = [pod_target('customer_io'),
               pod_target('CustomerIOLiveActivitiesAttributes', pod_name: 'CustomerIOLiveActivitiesAttributes'),
               pod_target('CustomerIOLiveActivitiesTemplates', pod_name: 'CustomerIOLiveActivitiesTemplates'),
               pod_target('CioFirebaseWrapper', pod_name: 'CioFirebaseWrapper')]
    error = assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer(targets, pods)) }
    assert_match(/CocoaPods releases: CioFirebaseWrapper, CustomerIOLiveActivitiesAttributes, CustomerIOLiveActivitiesTemplates\./,
                 error.message)
    assert_includes error.message, %q(pod 'customer_io/fcm-core', :path => ".symlinks/plugins/customer_io/ios")
    assert_includes error.message, 'doc/fcm-firebase-13.md'
    assert_includes error.message, %q(pod 'customer_io_richpush/fcm', :path => ".symlinks/plugins/customer_io/ios")
    assert_includes error.message, '"Up to Next Major Version" from 5.0.0'
    assert_includes error.message, 'LiveActivities_Attributes and LiveActivities_Templates'
    assert_includes error.message, 'doc/migrate-5-to-6.md'
  end

  def test_trunk_advice_for_a_swift_package_manager_app_points_at_flutterfire
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    targets = [pod_target('customer_io_richpush', %w[customer_io_richpush/fcm], pod_name: 'customer_io_richpush'),
               pod_target('CioFirebaseWrapper', %w[CioFirebaseWrapper CioFirebaseWrapper/Core CioFirebaseWrapper/FirebaseMessaging],
                          pod_name: 'CioFirebaseWrapper')]
    registrations['customer_io_richpush'] = RICH_PUSH
    error = assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.refuse_trunk_pods!(installer(targets, project)) }
    assert_includes error.message, "FirebaseMessaging comes from FlutterFire's firebase_messaging"
    refute_includes error.message, "pod 'customer_io/fcm'"
  end

  # An add-to-app host links the plugin from the Flutter module's .ios folder, so the suggested lines use that path.
  def test_trunk_advice_uses_the_plugin_path_of_an_add_to_app_host
    registrations['customer_io'] = PLUGIN
    mod = File.join(@dir, 'my_flutter')
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => false }), mod)
    plugin_dir = File.join(mod, '.ios', '.symlinks', 'plugins', 'customer_io', 'ios')
    targets = [pod_target('customer_io'),
               pod_target('CioFirebaseWrapper', %w[CioFirebaseWrapper/Core], pod_name: 'CioFirebaseWrapper')]
    error = assert_raises(Pod::Informative) do
      CustomerIOFlutter::SwiftPackages.refuse_trunk_pods!(installer(targets, project, plugin_dir: plugin_dir))
    end
    assert_includes error.message, %q(pod 'customer_io/fcm-core', :path => "../my_flutter/.ios/.symlinks/plugins/customer_io/ios")
    assert_includes error.message, %q(pod 'customer_io_richpush/fcm', :path => "../my_flutter/.ios/.symlinks/plugins/customer_io/ios")
  end

  # A folder name with a quote still gives a Podfile line Ruby can read.
  def test_suggested_paths_are_valid_ruby_strings
    registrations['customer_io'] = PLUGIN
    plugin_dir = File.join(@dir, "Client's Flutter", '.ios', '.symlinks', 'plugins', 'customer_io', 'ios')
    targets = [pod_target('customer_io'),
               pod_target('CioFirebaseWrapper', %w[CioFirebaseWrapper/Core], pod_name: 'CioFirebaseWrapper')]
    error = assert_raises(Pod::Informative) do
      CustomerIOFlutter::SwiftPackages.refuse_trunk_pods!(installer(targets, project, plugin_dir: plugin_dir))
    end
    line = error.message[/pod 'customer_io\/fcm-core', :path => ".*?"(?=`)/]
    refute_nil line
    path = nil
    eval("path = #{line.split(':path => ', 2)[1]}", binding, __FILE__, __LINE__) # rubocop:disable Security/Eval
    assert_equal "../Client's Flutter/.ios/.symlinks/plugins/customer_io/ios", path
  end

  def test_trunk_advice_for_cio_firebase_wrapper_core_does_not_add_cocoapods_firebase
    registrations['customer_io'] = PLUGIN
    targets = [pod_target('customer_io'),
               pod_target('CioFirebaseWrapper', %w[CioFirebaseWrapper/Core], pod_name: 'CioFirebaseWrapper')]
    error = assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.refuse_trunk_pods!(installer(targets, project)) }
    assert_includes error.message, %q(pod 'customer_io/fcm-core', :path => ".symlinks/plugins/customer_io/ios")
    assert_includes error.message, "Don't use `customer_io/fcm`"
  end

  def test_the_widget_range_starts_at_the_pins_major_version
    registrations['customer_io'] = PLUGIN.merge(version: '6.1.4')
    targets = [pod_target('CustomerIOLiveActivitiesAttributes', pod_name: 'CustomerIOLiveActivitiesAttributes')]
    error = assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.refuse_trunk_pods!(installer(targets, project)) }
    assert_includes error.message, '"Up to Next Major Version" from 6.0.0'
  end

  def test_other_pods_with_similar_names_are_not_refused
    targets = [pod_target('customer_io'), pod_target('customer_io_richpush', pod_name: 'customer_io_richpush'),
               pod_target('FirebaseMessaging', pod_name: 'FirebaseMessaging'),
               pod_target('CustomerSupportKit', pod_name: 'CustomerSupportKit')]
    CustomerIOFlutter::SwiftPackages.refuse_trunk_pods!(installer(targets, project))
  end

  # With the root pod the plugin would be built twice (and the extension's push product fails to link), so it's refused.
  def test_refuses_the_plugin_pod_when_flutter_uses_swift_package_manager
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true, 'macos' => false }))
    specs = %w[customer_io customer_io/fcm customer_io/geofence customer_io/liveactivities customer_io/nopush]
    error = assert_raises(Pod::Informative) do
      CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io', specs)], project))
    end
    assert_includes error.message, 'Swift Package Manager is on for this app'
    assert_includes error.message, '(customer_io, customer_io/fcm, customer_io/geofence, customer_io/liveactivities, customer_io/nopush)'
    assert_includes error.message, "  customerio_geofence_enabled=true\n  customerio_live_activities_enabled=true"
    refute_includes error.message, 'customerio_location_enabled'
    assert_includes error.message, 'pubspec.yaml has firebase_messaging'
    assert_includes error.message, 'enable-swift-package-manager: false'
  end

  # Subspec lines alone (the CocoaPods setup steps, left in after switching on Swift Package Manager) build nothing; 5.3.0
  # built such apps, so they get a warning and the install goes on.
  def test_warns_about_subspec_lines_when_flutter_uses_swift_package_manager
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    Pod::UI.warnings.clear if Pod::UI.respond_to?(:warnings)
    specs = %w[customer_io/fcm customer_io/location]
    CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io', specs)], project))
    warning = Pod::UI.warnings.last.to_s
    assert_includes warning, "lines in ios/Podfile (customer_io/fcm, customer_io/location) don't change it"
    assert_includes warning, '`customer_io/fcm` still installs FirebaseMessaging from CocoaPods'
    assert_includes warning, '  customerio_location_enabled=true'
  end

  def test_a_pod_without_sources_is_left_alone
    registrations['customer_io'] = PLUGIN
    CustomerIOFlutter::SwiftPackages.apply!(installer([pod_target('customer_io', %w[customer_io/fcm])], project))
  end

  def test_the_plugin_pods_and_pods_that_import_them_build_the_active_architecture_in_debug
    registrations['customer_io'] = PLUGIN
    pods = project
    plugin = framework(pods, 'customer_io')
    registrant = framework(pods, 'FlutterPluginRegistrant')
    other = framework(pods, 'Other')
    # A Podfile may also set Release to NO; that one stays.
    [plugin, registrant, other].each do |t|
      t.build_configurations.each { |c| c.build_settings['ONLY_ACTIVE_ARCH'] = 'NO' }
    end
    plugin_target = pod_target('customer_io', static: false)
    targets = [plugin_target,
               pod_target('FlutterPluginRegistrant', %w[FlutterPluginRegistrant], pod_name: 'FlutterPluginRegistrant',
                                                                                 static: false, dependencies: [plugin_target]),
               pod_target('Other', %w[Other], pod_name: 'Other', static: false)]
    CustomerIOFlutter::SwiftPackages.apply!(installer(targets, pods))
    debug = ->(t) { t.build_configurations.find { |c| c.name == 'Debug' }.build_settings['ONLY_ACTIVE_ARCH'] }
    release = ->(t) { t.build_configurations.find { |c| c.name == 'Release' }.build_settings['ONLY_ACTIVE_ARCH'] }
    assert_equal %w[YES YES NO], [plugin, registrant, other].map(&debug)
    assert_equal %w[NO NO NO], [plugin, registrant, other].map(&release)
  end

  def test_the_swift_package_manager_refusal_explains_installs_run_outside_the_ios_folder
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    install = installer([pod_target('customer_io')], project)
    hint = 'Run it from the ios folder instead'
    error = Dir.chdir(@dir) { assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(install) } }
    assert_includes error.message, hint
    error = Dir.chdir(@ios) { assert_raises(Pod::Informative) { CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(install) } }
    refute_includes error.message, hint
  end

  def test_the_swift_package_manager_refusal_names_no_gradle_keys_without_module_subspecs
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    error = assert_raises(Pod::Informative) do
      CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io')], project))
    end
    refute_includes error.message, 'gradle.properties'
    refute_includes error.message, 'firebase_messaging'
  end

  def test_an_add_to_app_host_reads_its_flutter_modules_setting
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    mod = File.join(@dir, 'my_flutter')
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => false }), mod)
    plugin_dir = File.join(mod, '.ios', '.symlinks', 'plugins', 'customer_io', 'ios')
    CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io')], project, plugin_dir: plugin_dir))
  end

  def test_a_plugin_pod_linked_some_other_way_is_not_refused
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io')], project,
                                                                 plugin_dir: File.join(@dir, 'vendor', 'customer_io', 'ios')))
  end

  def test_rich_push_alone_is_fine_with_swift_package_manager
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    targets = [pod_target('customer_io_richpush', %w[customer_io_richpush/fcm], pod_name: 'customer_io_richpush')]
    CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer(targets, project))
  end

  def test_the_plugin_pod_is_fine_without_swift_package_manager
    [nil, '{}', '{"swift_package_manager_enabled":{"ios":false}}'].each do |content|
      FileUtils.rm_f(File.join(@dir, '.flutter-plugins-dependencies'))
      write_plugins_dependencies(content) if content
      CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io')], project))
    end
  end

  # CocoaPods' installer

  class FakeInstaller
    attr_reader :pod_targets, :validated

    def initialize(pod_targets)
      @pod_targets = pod_targets
    end

    def aggregate_targets
      []
    end

    def config
      Config.new('/nonexistent/ios')
    end

    def sandbox
      Sandbox.new('/nonexistent/ios/Pods/Target Support Files', '/nonexistent/ios/.symlinks/plugins/customer_io/ios')
    end

    def podfile
      Podfile.new(Options.new(false))
    end

    private

    def validate_targets
      @validated = true
    end

    def run_podfile_post_install_hooks; end
  end

  def test_trunk_pods_are_refused_before_cocoapods_validates_targets
    install = FakeInstaller.new([pod_target('CioFirebaseWrapper', pod_name: 'CioFirebaseWrapper')])
    install.singleton_class.prepend(CustomerIOFlutter::SwiftPackages::InstallerHook)
    error = assert_raises(Pod::Informative) { install.send(:validate_targets) }
    assert_match(/customer_io_richpush\/fcm/, error.message)
    assert_nil install.validated

    clean = FakeInstaller.new([pod_target('customer_io')])
    clean.singleton_class.prepend(CustomerIOFlutter::SwiftPackages::InstallerHook)
    clean.send(:validate_targets)
    assert clean.validated
  end

  def test_packages_are_added_after_the_podfiles_post_install
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    install = FakeInstaller.new([pod_target('customer_io')])
    install.define_singleton_method(:pods_project) { pods }
    install.define_singleton_method(:pod_target_subprojects) { [] }
    install.define_singleton_method(:target_installation_results) { nil }
    support = File.join(@ios, 'Pods', 'Target Support Files')
    install.define_singleton_method(:sandbox) { Sandbox.new(support) }
    install.singleton_class.prepend(CustomerIOFlutter::SwiftPackages::InstallerHook)
    install.send(:run_podfile_post_install_hooks)
    assert_equal BASE_PRODUCTS.size, target.package_product_dependencies.size
  end

  def test_pod_install_warns_about_firebase_messaging_from_both
    install = FakeInstaller.new([])
    plugin = pod_target('customer_io', %w[customer_io customer_io/nopush customer_io/fcm])
    firebase = pod_target('FirebaseMessaging', %w[FirebaseMessaging], pod_name: 'FirebaseMessaging')
    runner = AggregateTarget.new([app_target('Runner', %w[FirebaseMessaging])], [plugin, firebase])
    install.define_singleton_method(:aggregate_targets) { [runner] }
    install.define_singleton_method(:pods_project) { nil }
    install.define_singleton_method(:pod_target_subprojects) { [] }
    install.define_singleton_method(:target_installation_results) { nil }
    install.singleton_class.prepend(CustomerIOFlutter::SwiftPackages::InstallerHook)
    Pod::UI.warnings.clear
    install.send(:run_podfile_post_install_hooks)
    assert_includes Pod::UI.warnings.map(&:to_s).join, 'Runner gets FirebaseMessaging twice'
  end

  # Swaps Pod::Installer for a class recording CocoaPods' steps, so the plugins' hooks go onto it through their own
  # registration code. Without hook_steps it lacks the two private steps the hook runs in.
  def with_pod_installer(hook_steps: true)
    original = Pod.const_get(:Installer, false) if Pod.const_defined?(:Installer, false)
    Pod.send(:remove_const, :Installer) if original
    installer_class = Class.new do
      attr_reader :calls

      def initialize
        @calls = []
      end
    end
    if hook_steps
      installer_class.class_eval do
        def validate_targets
          @calls << :cocoapods_validate
        end

        def run_podfile_post_install_hooks
          @calls << :cocoapods_post_install
        end
        private :validate_targets, :run_podfile_post_install_hooks
      end
    end
    Pod.const_set(:Installer, installer_class)
    yield installer_class
  ensure
    Pod.send(:remove_const, :Installer)
    Pod.const_set(:Installer, original) if original
  end

  def test_react_native_plugin_in_the_same_install_keeps_its_own_registrations_and_hook
    react_native = CustomerIO::SwiftPackages
    react_native.registrations.clear
    flutter = CustomerIOFlutter::SwiftPackages
    with_pod_installer do |installer_class|
      flutter.register(Spec.new('customer_io'), **PLUGIN)
      react_native.register(Spec.new('customerio-reactnative'), version: '5.4.0', products: %w[DataPipelines])
      flutter.register(Spec.new('customer_io_richpush'), version: '5.3.2', products: [], subspecs: { 'fcm' => %w[MessagingPushFCM] })

      assert_equal %w[customer_io customer_io_richpush], flutter.registrations.keys
      assert_equal %w[customerio-reactnative], react_native.registrations.keys
      assert_includes installer_class.ancestors, flutter::InstallerHook
      assert_includes installer_class.ancestors, react_native::InstallerHook

      install = installer_class.new
      flutter.stub(:refuse_unsupported_pods!, ->(i) { i.calls << :flutter_validate }) do
        flutter.stub(:regenerate_if_flattening_changed!, nil) do
          flutter.stub(:apply!, ->(i) { i.calls << :flutter_post_install }) do
            flutter.stub(:warn_about_duplicate_firebase_messaging, nil) do
              install.send(:validate_targets)
              install.send(:run_podfile_post_install_hooks)
            end
          end
        end
      end
      assert_equal %i[react_native_validate flutter_validate cocoapods_validate
                      cocoapods_post_install flutter_post_install react_native_post_install], install.calls
    end
  ensure
    react_native.registrations.clear
  end

  def test_cocoapods_without_the_hook_steps_stops_the_install_that_loads_the_podspec
    with_pod_installer(hook_steps: false) do |installer_class|
      # CocoaPods evaluates the plugin's podspecs from inside Installer#install!, while it resolves dependencies.
      spec = Spec.new('customer_io')
      plugin = PLUGIN
      installer_class.define_method(:install!) { CustomerIOFlutter::SwiftPackages.register(spec, **plugin) }

      error = assert_raises(Pod::Informative) { installer_class.new.install! }
      version = defined?(Pod::VERSION) ? Pod::VERSION : 'unknown'
      assert_includes error.message, "customer_io couldn't hook into CocoaPods #{version}"
      assert_includes error.message, '`validate_targets` or `run_podfile_post_install_hooks`'
      assert_includes error.message, "`no such module` for customerio-ios's modules"
      assert_includes error.message, 'CocoaPods 1.16.2 and 1.17.0'
      assert_includes error.message, 'https://github.com/customerio/customerio-flutter/issues'
    end
  end

  # incremental_installation keeps a target whose inputs didn't change; whether it's flattened depends on the other
  # variants, so a change there must regenerate everything.

  def test_two_static_variants_becoming_one_regenerate_every_target
    registrations['customer_io'] = PLUGIN
    last_generated_project('customer_io', 'customer_io' => false, 'customer_io-location' => false)
    install = installer([pod_target('customer_io')], nil, incremental: true)
    CustomerIOFlutter::SwiftPackages.regenerate_if_flattening_changed!(install)
    assert install.clean_install
  end

  def test_one_static_variant_becoming_two_regenerate_every_target
    registrations['customer_io'] = PLUGIN
    last_generated_project('customer_io', 'customer_io' => true)
    targets = [pod_target('customer_io'), pod_target('customer_io-location', %w[customer_io customer_io/location])]
    install = installer(targets, nil, incremental: true)
    CustomerIOFlutter::SwiftPackages.regenerate_if_flattening_changed!(install)
    assert install.clean_install
  end

  def test_unchanged_flattening_or_a_full_install_keeps_cocoapods_incremental
    registrations['customer_io'] = PLUGIN
    last_generated_project('customer_io', 'customer_io' => true)
    same = installer([pod_target('customer_io')], nil, incremental: true)
    CustomerIOFlutter::SwiftPackages.regenerate_if_flattening_changed!(same)
    refute same.clean_install

    two = [pod_target('customer_io'), pod_target('customer_io-location', %w[customer_io customer_io/location])]
    full = installer(two, nil, incremental: false)
    CustomerIOFlutter::SwiftPackages.regenerate_if_flattening_changed!(full)
    refute full.clean_install

    first = installer([pod_target('customer_io')], nil, incremental: true)
    FileUtils.rm_rf(File.join(@ios, 'Pods', 'customer_io.xcodeproj'))
    CustomerIOFlutter::SwiftPackages.regenerate_if_flattening_changed!(first)
    refute first.clean_install
  end

  # Ruby 2.6's require_relative loads the file again when a podspec reaches it by another path.
  def test_a_second_load_through_another_path_keeps_the_registrations_and_the_hook
    registrations['customer_io'] = PLUGIN
    before = registrations
    hook = CustomerIOFlutter::SwiftPackages::InstallerHook
    linked = File.join(@dir, 'plugin-ios')
    File.symlink(File.join(REPO_ROOT, 'ios'), linked)
    verbose = $VERBOSE
    $VERBOSE = false # Ruby warns about a redefined constant unless warnings are off
    assert_output('', '') { load File.join(linked, 'cocoapods_swift_packages.rb') }

    assert_same before, registrations
    assert_equal({ 'customer_io' => PLUGIN }, registrations)
    assert_same hook, CustomerIOFlutter::SwiftPackages::InstallerHook
  ensure
    $VERBOSE = verbose
  end

  # The real podspecs

  def podspec(name)
    skip 'needs the cocoapods gem' unless COCOAPODS_LOADED
    Pod::Specification.from_file(File.join(REPO_ROOT, 'ios', "#{name}.podspec"))
  end

  def native_sdk_version
    File.read(File.join(REPO_ROOT, 'pubspec.yaml'))[/^\s*native_sdk_version:\s*(\S+)/, 1]
  end

  def all_dependencies(spec)
    ([spec] + spec.recursive_subspecs).flat_map { |s| s.dependencies(Pod::Platform.ios) }.map(&:name).uniq
  end

  def test_the_plugin_podspec_installs_no_customer_io_pod_and_registers_the_pin
    spec = podspec('customer_io')
    names = all_dependencies(spec)
    assert_empty names.grep(CustomerIOFlutter::SwiftPackages::TRUNK_POD)
    assert_equal %w[FirebaseMessaging Flutter], names.sort
    assert_equal %w[fcm fcm-core geofence liveactivities location nopush], spec.subspecs.map(&:base_name).sort
    assert_equal ['nopush'], spec.default_subspecs
    fcm = spec.subspecs.find { |s| s.base_name == 'fcm' }
    firebase = fcm.dependencies(Pod::Platform.ios).find { |d| d.name == 'FirebaseMessaging' }
    assert_equal ['< 14.0.0', '>= 8.7.0'], firebase.requirement.as_list.sort
    fcm_core = spec.subspecs.find { |s| s.base_name == 'fcm-core' }
    assert_equal %w[Flutter], fcm_core.dependencies(Pod::Platform.ios).map(&:name)
    conditions = spec.subspecs.map { |sub| [sub.base_name, sub.attributes_hash.dig('pod_target_xcconfig', 'OTHER_SWIFT_FLAGS')] }.to_h
    assert_equal({ 'nopush' => nil, 'fcm' => nil, 'fcm-core' => nil, 'location' => '-DCIO_LOCATION_ENABLED',
                   'geofence' => '-DCIO_LOCATION_ENABLED -DCIO_GEOFENCE_ENABLED',
                   'liveactivities' => '-DCIO_LIVEACTIVITIES_ENABLED' }, conditions)
    assert_equal native_sdk_version, spec.attributes_hash['pod_target_xcconfig']['CUSTOMERIO_IOS_VERSION']

    registration = registrations.fetch('customer_io')
    assert_equal native_sdk_version, registration[:version]
    assert_equal PLUGIN[:products], registration[:products]
    assert_equal PLUGIN[:subspecs], registration[:subspecs]
  end

  def test_the_rich_push_podspec_is_a_static_pod_with_a_source_file_in_its_subspec
    spec = podspec('customer_io_richpush')
    assert_empty all_dependencies(spec)
    assert spec.static_framework
    assert_equal ['fcm'], spec.default_subspecs
    fcm = spec.subspecs.find { |s| s.base_name == 'fcm' }
    pattern = fcm.attributes_hash['source_files']
    refute_empty Dir.glob(File.join(REPO_ROOT, 'ios', pattern))
    assert_equal native_sdk_version, spec.attributes_hash['pod_target_xcconfig']['CUSTOMERIO_IOS_VERSION']
    assert_equal({ version: native_sdk_version, products: [], subspecs: { 'fcm' => %w[MessagingPushFCM] } },
                 registrations.fetch('customer_io_richpush'))
  end

  # Outside Swift Package Manager, each optional module's code needs its subspec's condition as well as the module.
  def test_the_plugin_gates_optional_modules_on_their_subspec_conditions
    conditions = { 'CioLocation' => 'CIO_LOCATION_ENABLED', 'CioLocationGeofence' => 'CIO_GEOFENCE_ENABLED',
                   'CioLiveActivities' => 'CIO_LIVEACTIVITIES_ENABLED' }
    guards = Dir.glob(File.join(REPO_ROOT, 'ios', 'customer_io', 'Sources', '**', '*.swift'))
                .flat_map { |f| File.readlines(f).grep(/^\s*#(?:else)?if\b.*canImport\(Cio/) }.map(&:strip)
    refute_empty guards
    guards.each do |line|
      mod = line[/canImport\((Cio\w+)\)/, 1]
      assert_equal "#if canImport(#{mod}) && (SWIFT_PACKAGE || #{conditions.fetch(mod)})", line
    end
  end

  # Swift Package Manager mode links what the CocoaPods path links with `fcm` and every optional module (there,
  # android/gradle.properties switches the optional modules, and FCM is always linked). test/native_sdk_pin_test.dart
  # checks the pin.
  def test_package_swift_matches_the_podspec
    podspec('customer_io')
    manifest = File.read(File.join(REPO_ROOT, 'ios', 'customer_io', 'Package.swift'))
    products = manifest.scan(/\.product\(name: "([^"]+)", package: "customerio-ios"\)/).flatten.uniq.sort
    registration = registrations.fetch('customer_io')
    expected = registration[:products] + registration[:subspecs].reject { |name, _| name == 'nopush' }.values.flatten
    assert_equal expected.uniq.sort, products
  end
end

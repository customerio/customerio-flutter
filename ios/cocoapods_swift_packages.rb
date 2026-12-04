# frozen_string_literal: true

require 'json'
require 'pathname'

# On Ruby 2.6, require_relative loads this file again when the two podspecs reach it by different paths (one through a
# symlink and one through the real folder, for example). The first load holds the registrations and the hook, so a
# second one stops here instead of redefining them.
return if defined?(CustomerIOFlutter::SwiftPackages)

# Its own namespace: customerio-reactnative defines CustomerIO::SwiftPackages, and one `pod install` can load both
# plugins (a native host embedding a Flutter module and React Native).
module CustomerIOFlutter
  # Gives the customer_io and customer_io_richpush pods customerio-ios as a Swift package, for apps whose pods CocoaPods
  # installs: apps with Flutter's Swift Package Manager support turned off, add-to-app host apps (Flutter has no Swift
  # Package Manager support for modules), and Notification Service Extensions set up with
  # `pod 'customer_io_richpush/fcm'`. No Customer.io pod is installed: customerio-ios publishes only its Swift package
  # after 5.3.2. Flutter's Swift Package Manager mode doesn't use this file; it builds ios/customer_io/Package.swift.
  #
  # Each podspec registers its pod here. The hook runs inside CocoaPods' installer:
  # - before CocoaPods validates its targets, it refuses installs this plugin can't serve: customerio-ios's CocoaPods
  #   pods, and the customer_io pod while Flutter already builds the plugin with Swift Package Manager;
  # - after the Podfile's post_install and before CocoaPods writes the projects, it adds the customerio-ios package and
  #   its products to each registered pod's Xcode target, and warns about app targets that get FirebaseMessaging from
  #   both Firebase's Swift package and a pod.
  #
  # Adapted from customerio-reactnative's ios/cocoapods_swift_packages.rb, without its React Native parts.
  module SwiftPackages
    CUSTOMERIO_IOS_URL = 'https://github.com/customerio/customerio-ios.git'
    # Swift packages build their modules into the shared products folder, ${BUILD_DIR}/<configuration><platform>,
    # which CocoaPods calls PODS_CONFIGURATION_BUILD_DIR. `flutter build ios` passes BUILD_DIR and not SYMROOT, so a
    # SYMROOT-based path (React Native's) would point at another folder there.
    SEARCH_PATH = '${PODS_CONFIGURATION_BUILD_DIR}'
    STATIC_LIBRARY = 'com.apple.product-type.library.static'
    # Pods customerio-ios published to CocoaPods trunk up to 5.3.2.
    TRUNK_POD = /\A(CustomerIO[A-Za-z]*|CioFirebaseWrapper)\z/.freeze
    PLUGIN_POD = 'customer_io'
    # Where Flutter's podhelper links the plugin in an app; an add-to-app host links it from the module's .ios folder.
    POD_PATH = '.symlinks/plugins/customer_io/ios'
    MIGRATION_GUIDE = 'https://github.com/customerio/customerio-flutter/blob/main/doc/migrate-5-to-6.md'
    FCM_GUIDE = 'https://github.com/customerio/customerio-flutter/blob/main/doc/fcm-firebase-13.md'
    FIREBASE_MESSAGING = 'FirebaseMessaging'
    ISSUES = 'https://github.com/customerio/customerio-flutter/issues'
    # The CocoaPods installer steps the hook runs in, and the CocoaPods versions this plugin is tested with (the
    # samples' Gemfiles and local installs).
    HOOK_STEPS = %i[validate_targets run_podfile_post_install_hooks].freeze
    TESTED_COCOAPODS = %w[1.16.2 1.17.0].freeze
    # customer_io subspecs and the android/gradle.properties keys that turn the same modules on in Swift Package
    # Manager mode (ios/customer_io/Package.swift reads them).
    GRADLE_SWITCHES = {
      'location' => 'customerio_location_enabled',
      'geofence' => 'customerio_geofence_enabled',
      'liveactivities' => 'customerio_live_activities_enabled',
    }.freeze

    @registrations = {}

    class << self
      attr_reader :registrations

      # Called from a podspec.
      # - version: the customerio-ios version, pinned exactly (pubspec.yaml's native_sdk_version)
      # - products: customerio-ios products the pod always links
      # - subspecs: subspec name => customerio-ios products it adds
      def register(spec, version:, products:, subspecs: {})
        @registrations[spec.name] = { version: version, products: products, subspecs: subspecs }
        install_hook
      end

      def install_hook
        return unless defined?(::Pod::Installer)
        return if ::Pod::Installer.ancestors.include?(InstallerHook)

        # Without the hook, customer_io gets no customerio-ios package and the app fails to build much later with
        # `no such module`. CocoaPods evaluates this podspec from inside Installer#install!, so no override of a step
        # that has already started can stop that install: it stops here, and CocoaPods reports the podspec as invalid
        # with this message.
        raise ::Pod::Informative, unsupported_cocoapods_message unless missing_hook_steps.empty?

        ::Pod::Installer.prepend(InstallerHook)
      end

      def unsupported_cocoapods_message
        version = defined?(::Pod::VERSION) ? ::Pod::VERSION : 'unknown'
        "customer_io couldn't hook into CocoaPods #{version}: its installer has no " \
          "#{missing_hook_steps.map { |step| "`#{step}`" }.join(' or ')} step, which customer_io uses to add the " \
          'customerio-ios Swift package to its pods. Without it, the build fails with `no such module` for ' \
          "customerio-ios's modules. customer_io is tested with CocoaPods #{TESTED_COCOAPODS.join(' and ')}; " \
          "use one of those, or report this at #{ISSUES} with your CocoaPods version."
      end

      def refuse_unsupported_pods!(installer)
        refuse_trunk_pods!(installer)
        refuse_plugin_pod_in_swift_package_manager_mode!(installer)
      end

      # With `incremental_installation`, CocoaPods keeps a target whose inputs didn't change, but whether apply!
      # flattens a static target depends on how many static variants of its pod the install has. When a target in the
      # last generated project was flattened the other way (one static variant became two, or two became one), its kept
      # copy and the regenerated xcconfigs would point at different module map folders. This asks CocoaPods to
      # regenerate every target for this install, as `pod install --clean-install` does.
      def regenerate_if_flattening_changed!(installer)
        return unless installer.podfile.installation_options.incremental_installation
        return if installer.clean_install

        projects = {}
        changed = registrations.keys.flat_map do |pod_name|
          pod_targets = installer.pod_targets.select { |t| t.pod_name == pod_name }
          flatten = pod_targets.count(&:build_as_static_library?) == 1
          pod_targets.select do |pod_target|
            was_flattened = flattened_last_time(installer.sandbox, pod_target, projects)
            !was_flattened.nil? && was_flattened != (flatten && pod_target.build_as_static_library?)
          end
        end
        return if changed.empty?

        ::Pod::UI.message "customer_io: #{changed.map(&:label).join(', ')} moves between its own build folder and " \
                          'the shared one, so every pod target is regenerated.'
        installer.clean_install = true
      end

      def apply!(installer)
        # With `skip_pods_project_generation`, CocoaPods generates no projects, so whatever builds the pods adds the
        # package (doc/migrate-5-to-6.md). Not keyed on a nil pods_project: an incremental generate_multiple_pod_projects
        # install can regenerate pod sub-projects while keeping the main project.
        return if installer.podfile.installation_options.skip_pods_project_generation?

        # With `incremental_installation`, CocoaPods regenerates only the targets whose inputs changed and keeps the
        # others as written last time. The podspecs put everything that decides the packages (the pin and the
        # subspecs) into the spec, so a kept target already has the right packages and build settings. Whether a
        # static target is flattened isn't one of those inputs; regenerate_if_flattening_changed! (before CocoaPods
        # analyzes its cache) makes CocoaPods regenerate everything when it changes, so a kept target is flattened
        # exactly when the decision below says so.
        regenerated = installer.respond_to?(:generated_pod_targets) && installer.generated_pod_targets
        regenerated &&= regenerated.map(&:label)
        flattened = []
        registrations.each do |pod_name, registration|
          pod_targets = installer.pod_targets.select { |t| t.pod_name == pod_name }
          # Two static variants (app targets naming different subspecs) built into one shared folder would write the
          # same module map, Swift header and module, so each then stays in its own folder.
          flatten = pod_targets.count(&:build_as_static_library?) == 1
          pod_targets.each do |pod_target|
            if regenerated && !regenerated.include?(pod_target.label)
              flattened << pod_target if flatten && pod_target.build_as_static_library?
              next
            end
            # Podfile lines that name only subspecs, with no root pod beside them (a Swift Package Manager app, where
            # Flutter's podhelper leaves `pod 'customer_io'` out), give the pod no sources and no Xcode target.
            next unless pod_target.should_build?

            native_target = native_target_for(installer, pod_target)
            unless native_target.respond_to?(:package_product_dependencies)
              raise Pod::Informative, "#{pod_name}: couldn't find the Xcode target `#{pod_target.label}` in the " \
                                      'generated Pods projects to add customerio-ios to. Please report this with ' \
                                      'your Podfile: https://github.com/customerio/customerio-flutter/issues'
            end
            link_package(native_target, registration[:version], products_for(pod_target, registration))
            build_active_architecture_only(native_target)
            if flatten && native_target.product_type == STATIC_LIBRARY
              native_target.build_configurations.each do |config|
                config.build_settings['CONFIGURATION_BUILD_DIR'] = '${PODS_CONFIGURATION_BUILD_DIR}'
              end
              flattened << pod_target
            else
              native_target.build_configurations.each do |config|
                paths = Array(config.build_settings['SWIFT_INCLUDE_PATHS'] || '$(inherited)').flat_map(&:split)
                config.build_settings['SWIFT_INCLUDE_PATHS'] = (paths + [SEARCH_PATH]).uniq
              end
            end
          end
        end
        rewrite_module_map_paths(installer, flattened) unless flattened.empty?
        dependents_of_registered_pods(installer).each do |pod_target|
          next if regenerated && !regenerated.include?(pod_target.label)

          native_target = native_target_for(installer, pod_target)
          build_active_architecture_only(native_target) if native_target
        end
      end

      # An app target that links FirebaseMessaging from the firebase-ios-sdk Swift package and also gets the
      # FirebaseMessaging pod has two copies of Firebase. That's the likeliest slip while moving to the package: the
      # package added in Xcode with `customer_io/fcm` still in the Podfile. Checked per Podfile target, since each app
      # target gets its own pods.
      def warn_about_duplicate_firebase_messaging(installer)
        installer.aggregate_targets.each do |aggregate|
          next unless aggregate.pod_targets.any? { |t| t.pod_name == FIREBASE_MESSAGING }

          fcm = aggregate.pod_targets.any? { |t| t.pod_name == PLUGIN_POD && t.specs.any? { |s| s.name == "#{PLUGIN_POD}/fcm" } }
          aggregate.user_targets.select { |t| links_firebase_messaging_package?(t) }.each do |target|
            fix =
              if fcm
                'the FirebaseMessaging pod that `customer_io/fcm` installs. In ios/Podfile, change `customer_io/fcm` ' \
                  'to `customer_io/fcm-core`, then run `pod install` again. If another pod (such as FlutterFire\'s ' \
                  "firebase_messaging) still installs FirebaseMessaging, remove the firebase-ios-sdk package from #{target.name} instead."
              else
                'the FirebaseMessaging pod, which your Podfile or one of its pods (such as FlutterFire\'s firebase_messaging) ' \
                  "installs. Keep one: remove the firebase-ios-sdk package from #{target.name} in Xcode, or stop installing the pod."
              end
            Pod::UI.warn("customer_io: #{target.name} gets FirebaseMessaging twice, from the firebase-ios-sdk Swift " \
                         "package and from #{fix} Guide: #{FCM_GUIDE}")
          end
        end
      end

      # Per pod target: two app targets naming different subspecs get separate variants of the pod.
      def products_for(pod_target, registration)
        subspecs = pod_target.specs.map { |spec| spec.name.split('/', 2)[1] }.compact.uniq
        (registration[:products] + subspecs.flat_map { |s| registration[:subspecs].fetch(s, []) }).uniq
      end

      def refuse_trunk_pods!(installer)
        trunk = installer.pod_targets.map(&:pod_name).uniq.grep(TRUNK_POD).sort
        return if trunk.empty?

        raise Pod::Informative, <<~MSG
          customer_io gets customerio-ios from its Swift package, so it can't be installed together with these pods from customerio-ios's CocoaPods releases: #{trunk.join(', ')}.
          Remove the Podfile lines that add them, then run `pod install` again:
          - App target: remove any `pod 'CustomerIO/...'` or `pod 'CioFirebaseWrapper...'` line. #{app_target_advice(installer)}
          - Notification Service Extension: use `pod 'customer_io_richpush/fcm', :path => #{plugin_pod_path(installer)}`.
          - Live Activity widget: remove `pod 'CustomerIOLiveActivitiesAttributes'` and `pod 'CustomerIOLiveActivitiesTemplates'` (and the widget's `target` block if nothing else is left in it). In Xcode, select your project, open Package Dependencies, click +, enter #{CUSTOMERIO_IOS_URL}, choose "Up to Next Major Version" from #{widget_minimum_version}, and add the LiveActivities_Attributes and LiveActivities_Templates products to the widget target.
          Migration guide: #{MIGRATION_GUIDE}
        MSG
      end

      # In Swift Package Manager mode Flutter links the plugin from ios/customer_io/Package.swift and its podhelper
      # leaves `pod 'customer_io'` out, so a customer_io pod here comes from Podfile lines and would be a second copy.
      def refuse_plugin_pod_in_swift_package_manager_mode!(installer)
        pod_targets = installer.pod_targets.select { |t| t.pod_name == PLUGIN_POD }
        return if pod_targets.empty?

        root = installation_root(installer)
        project = flutter_project_for(plugin_pod_dir(installer, PLUGIN_POD))
        return unless project && flutter_swift_package_manager_enabled?(project)

        names = pod_targets.flat_map { |t| t.specs.map(&:name) }.uniq.sort
        subspecs = names.map { |name| name.split('/', 2)[1] }.compact
        # Subspec lines alone give the pod no sources, so nothing is built twice; 5.3.0 built these apps, so they get a
        # warning. With the root pod (`pod 'customer_io'`), the plugin would be built twice.
        duplicate = pod_targets.any?(&:should_build?)
        keys = GRADLE_SWITCHES.select { |subspec, _| subspecs.include?(subspec) }.values
        keys_text =
          if keys.empty?
            ''
          else
            "To keep the modules those lines turned on, add these lines to android/gradle.properties (in Swift Package " \
              "Manager mode they control iOS too):\n#{keys.map { |key| "  #{key}=true" }.join("\n")}\n"
          end
        fcm_text =
          if subspecs.include?('fcm')
            "In Swift Package Manager mode FirebaseMessaging comes from FlutterFire, not from `customer_io/fcm`: make " \
              "sure pubspec.yaml has firebase_messaging (a version with Swift Package Manager support).\n"
          else
            ''
          end
        # Flutter's podhelper looks for the plugin's Package.swift relative to the current folder, so from anywhere but
        # the Podfile's folder it adds `pod 'customer_io'` itself.
        cwd_text =
          if File.realpath(Dir.pwd) == File.realpath(root.to_s)
            ''
          else
            "This `pod install` ran outside the ios folder, so Flutter's podhelper added the customer_io pod itself. " \
              "Run it from the ios folder instead (`cd ios && pod install`), or let `flutter build ios` run it.\n"
          end

        unless duplicate
          firebase_text = subspecs.include?('fcm') ? ' `customer_io/fcm` still installs FirebaseMessaging from CocoaPods, a second copy next to FlutterFire\'s Swift package.' : ''
          Pod::UI.warn("customer_io: Swift Package Manager is on for this app, so Flutter builds the plugin from its Swift " \
                       "package, and the `pod 'customer_io/...'` lines in ios/Podfile (#{names.join(', ')}) don't change it." \
                       "#{firebase_text} Remove them.\n#{keys_text}#{fcm_text}Migration guide: #{MIGRATION_GUIDE}")
          return
        end

        raise Pod::Informative, <<~MSG
          Swift Package Manager is on for this app, so Flutter already builds the customer_io plugin from its Swift package. This install also has it as a pod (#{names.join(', ')}), which would add a second copy.
          #{cwd_text}Remove the `pod 'customer_io...'` lines from ios/Podfile (keep `pod 'customer_io_richpush/fcm'` in a Notification Service Extension if you have one), then build again.
          #{keys_text}#{fcm_text}To keep building the plugin with CocoaPods instead, turn Swift Package Manager off for this app: in pubspec.yaml, set `enable-swift-package-manager: false` under `flutter:` > `config:`, then run `flutter pub get` before `pod install`.
          Migration guide: #{MIGRATION_GUIDE}
        MSG
      end

      # The Flutter project whose podhelper linked this pod: `<project>/ios/.symlinks/plugins/customer_io/ios` in an app,
      # `<module>/.ios/.symlinks/plugins/customer_io/ios` in an add-to-app host. Nil for a pod path set up some other way.
      def flutter_project_for(pod_dir)
        symlinks = pod_dir[%r{\A(.*)/\.symlinks/plugins/[^/]+/}, 1]
        symlinks && File.dirname(symlinks)
      end

      # The project's `.flutter-plugins-dependencies` records whether Flutter builds its plugins with Swift Package Manager;
      # Flutter's podhelper reads the same field (and has already parsed the file by the time this runs). Add-to-app
      # modules record false.
      def flutter_swift_package_manager_enabled?(flutter_project)
        path = File.join(flutter_project, '.flutter-plugins-dependencies')
        File.file?(path) && JSON.parse(File.read(path)).dig('swift_package_manager_enabled', 'ios') == true
      end

      private

      # Whether the pod target's native target in the last generated project built into the shared folder; nil when
      # there's no such target. incremental_installation requires generate_multiple_pod_projects, so each pod has its
      # own project.
      def flattened_last_time(sandbox, pod_target, projects)
        path = sandbox.pod_target_project_path(pod_target.project_name).to_s
        return nil unless File.exist?(path)

        project = projects[path] ||= Xcodeproj::Project.open(path)
        native_target = project.targets.find { |t| t.name == pod_target.label }
        return nil unless native_target

        native_target.build_configurations.any? { |config| config.build_settings['CONFIGURATION_BUILD_DIR'] == SEARCH_PATH }
      end

      def missing_hook_steps
        HOOK_STEPS.reject do |step|
          ::Pod::Installer.private_method_defined?(step) || ::Pod::Installer.method_defined?(step)
        end
      end

      # What replaces customerio-ios's pods in the app target, which depends on how Flutter builds the plugin there.
      def app_target_advice(installer)
        if plugin_swift_package_manager_enabled?(installer)
          'Flutter builds the customer_io plugin with Swift Package Manager in this app, and it already links FCM ' \
            '(MessagingPushFCM, CioFirebaseWrapper); FirebaseMessaging comes from FlutterFire\'s firebase_messaging. ' \
            'Location, Geofence and Live Activities are switched by android/gradle.properties ' \
            '(customerio_location_enabled, customerio_geofence_enabled, customerio_live_activities_enabled).'
        elsif firebase_wrapper_core_only?(installer)
          "For FCM with FirebaseMessaging from your app (what `CioFirebaseWrapper/Core` did), use `pod " \
            "'customer_io/fcm-core', :path => #{plugin_pod_path(installer)}`: it links MessagingPushFCM and CioFirebaseWrapper " \
            "without the FirebaseMessaging pod. Don't use `customer_io/fcm`, which adds that pod, a second Firebase. " \
            'For Location, LocationGeofence and LiveActivities, use the `location`, `geofence` and `liveactivities` ' \
            'subspecs.'
        else
          "The customer_io pod links customerio-ios itself. For FCM push, add `pod 'customer_io/fcm-core', :path => " \
            "#{plugin_pod_path(installer)}` if the Podfile doesn't have it, and FirebaseMessaging from your app (Firebase's " \
            "Swift package, or FlutterFire's firebase_messaging): #{FCM_GUIDE}. `customer_io/fcm` brings the " \
            "FirebaseMessaging pod instead, as CioFirebaseWrapper's pod did, which stays on Firebase 12. For Location, " \
            'LocationGeofence and LiveActivities, use its `location`, `geofence` and `liveactivities` subspecs.'
        end
      end

      # The folder this install takes the plugin's pods from (both podspecs live in it): the given pod's, or else the first
      # of ours in the install; nil when neither is installed.
      def plugin_pod_dir(installer, name = nil)
        name ||= registrations.keys.find { |pod| installer.pod_targets.any? { |t| t.pod_name == pod } }
        name && File.expand_path(installer.sandbox.pod_dir(name).to_s, File.expand_path(installation_root(installer).to_s))
      end

      # That folder relative to the Podfile, as a Ruby string literal for the Podfile lines a message suggests (`dump`
      # escapes quotes in folder names).
      def plugin_pod_path(installer)
        pod_dir = plugin_pod_dir(installer)
        return POD_PATH.dump unless pod_dir

        Pathname.new(pod_dir).relative_path_from(Pathname.new(File.expand_path(installation_root(installer).to_s))).to_s.dump
      end

      # Whether Flutter builds the plugin with Swift Package Manager in the project that linked this plugin's pods.
      def plugin_swift_package_manager_enabled?(installer)
        pod_dir = plugin_pod_dir(installer)
        project = pod_dir && flutter_project_for(pod_dir)
        project ? flutter_swift_package_manager_enabled?(project) : false
      end

      def firebase_wrapper_core_only?(installer)
        specs = installer.pod_targets.select { |t| t.pod_name == 'CioFirebaseWrapper' }.flat_map { |t| t.specs.map(&:name) }
        specs.include?('CioFirebaseWrapper/Core') && !specs.include?('CioFirebaseWrapper/FirebaseMessaging')
      end

      # Swift package targets build only the active architecture in Debug, while Flutter's podhelper builds every pod for
      # all simulator architectures (ONLY_ACTIVE_ARCH = NO). A pod that imports package modules (ours, and pods that
      # import ours, such as FlutterPluginRegistrant in an add-to-app host) can only build the architecture the packages
      # were built for. `flutter build` passes ARCHS on the command line; a Debug simulator build started in Xcode doesn't.
      def build_active_architecture_only(native_target)
        native_target.build_configurations.each do |config|
          next unless config.type == :debug && config.build_settings['ONLY_ACTIVE_ARCH'] == 'NO'

          config.build_settings['ONLY_ACTIVE_ARCH'] = 'YES'
        end
      end

      def dependents_of_registered_pods(installer)
        installer.pod_targets.select do |pod_target|
          !registrations.key?(pod_target.pod_name) &&
            pod_target.recursive_dependent_targets.any? { |t| registrations.key?(t.pod_name) }
        end
      end

      # Xcode builds and links a target's package product dependencies (aggregate targets have none).
      def links_firebase_messaging_package?(target)
        target.respond_to?(:package_product_dependencies) &&
          target.package_product_dependencies.any? { |d| d.product_name == FIREBASE_MESSAGING }
      end

      def widget_minimum_version
        version = registrations.values.map { |r| r[:version] }.compact.first.to_s
        major = version[/\A\d+/] || '5'
        "#{major}.0.0"
      end

      def installation_root(installer)
        return installer.config.installation_root if installer.respond_to?(:config)

        Pod::Config.instance.installation_root
      end

      # The pod target's Xcode target, in the main Pods project or a generate_multiple_pod_projects sub-project.
      def native_target_for(installer, pod_target)
        results = installer.target_installation_results&.pod_target_installation_results
        result = results && results[pod_target.label]
        return result.native_target if result

        ([installer.pods_project] + Array(installer.pod_target_subprojects)).compact.each do |project|
          target = project.targets.find { |t| t.name == pod_target.label }
          return target if target
        end
        nil
      end


      def link_package(native_target, version, products)
        project = native_target.project
        package = project.root_object.package_references.find do |p|
          p.respond_to?(:repositoryURL) && p.repositoryURL == CUSTOMERIO_IOS_URL
        end
        unless package
          package = new_object(project, Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
          package.repositoryURL = CUSTOMERIO_IOS_URL
          project.root_object.package_references << package
        end
        package.requirement = { 'kind' => 'exactVersion', 'version' => version }

        native_target.package_product_dependencies
                     .select { |d| d.package == package && !products.include?(d.product_name) }
                     .each { |d| native_target.package_product_dependencies.delete(d) }
        products.each do |product|
          next if native_target.package_product_dependencies.any? { |d| d.package == package && d.product_name == product }

          dependency = new_object(project, Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
          dependency.package = package
          dependency.product_name = product
          native_target.package_product_dependencies << dependency
        end
      end

      # CocoaPods' ID generator can hand out an ID already in use during post_install; probe for a free one.
      def new_object(project, klass)
        uuid = project.generate_uuid
        uuid = project.generate_uuid while project.objects_by_uuid.key?(uuid)
        object = klass.new(project, uuid)
        object.initialize_defaults
        object
      end

      # A static-library pod built into the shared products folder leaves its module map at `<module>.modulemap`
      # instead of `<label>/<module>.modulemap`. Every xcconfig that points at the old path follows it: the app targets'
      # and those of pods that depend on this one (FlutterPluginRegistrant in an add-to-app host). CocoaPods wrote them
      # before post_install and doesn't write them again, and this runs after the Podfile's own post_install.
      def rewrite_module_map_paths(installer, pod_targets)
        root = installer.sandbox.target_support_files_root.to_s
        # Relative to root: a project path with [ or ] would otherwise read as a glob pattern and match nothing.
        Dir.glob('*/*.xcconfig', base: root).each do |relative|
          path = File.join(root, relative)
          text = File.read(path)
          updated = pod_targets.reduce(text) do |acc, t|
            acc.gsub("${PODS_CONFIGURATION_BUILD_DIR}/#{t.label}/#{t.product_module_name}.modulemap",
                     "${PODS_CONFIGURATION_BUILD_DIR}/#{t.product_module_name}.modulemap")
          end
          File.write(path, updated) unless updated == text
        end
      end
    end

    module InstallerHook
      private

      # CocoaPods' own checks would otherwise reject some trunk pods first (CioFirebaseWrapper defines no module map),
      # with a message that says nothing about what replaces them.
      def validate_targets
        CustomerIOFlutter::SwiftPackages.refuse_unsupported_pods!(self)
        super
        CustomerIOFlutter::SwiftPackages.regenerate_if_flattening_changed!(self)
      end

      def run_podfile_post_install_hooks
        super
        CustomerIOFlutter::SwiftPackages.apply!(self)
        CustomerIOFlutter::SwiftPackages.warn_about_duplicate_firebase_messaging(self)
      end
    end
  end
end

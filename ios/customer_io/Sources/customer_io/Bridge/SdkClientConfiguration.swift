import CioInternalCommon

/// Extension on `SdkClient` to provide configuration functionality.
///
/// **Note**: Due to Swift limitations with static methods in protocol extensions, static functions
/// in this extension should be called using `CustomerIOSdkClient.` to ensure correct behavior.
extension SdkClient {
    /// Configures and overrides the shared `SdkClient` instance with provided parameters.
    ///
    /// Leaves the shared client unchanged when required parameters are missing.
    ///
    /// - Parameters:
    ///  - using: Dictionary containing values required for `SdkClient` protocol.
    @available(iOSApplicationExtension, unavailable)
    static func configure(using args: [String: Any?]) {
        guard let source = args["source"] as? String,
              let version = args["version"] as? String
        else {
            DIGraphShared.shared.logger.error("Missing required parameters for SdkClient configuration in args: \(args)")
            return
        }

        let client = CustomerIOSdkClient(source: source, sdkVersion: version)
        DIGraphShared.shared.override(value: client, forType: SdkClient.self)
    }
}

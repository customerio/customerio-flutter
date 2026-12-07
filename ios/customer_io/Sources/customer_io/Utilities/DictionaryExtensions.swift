import CioInternalCommon

extension Dictionary where Key == String, Value == AnyHashable {
    /// Retrieves a value from dictionary for given key and casts it to given type, logging an error
    /// when the key is missing or the value cannot be cast.
    ///
    /// - Parameters:
    ///   - key: Key to look up in the dictionary.
    /// - Returns: The value associated with the key, cast to given type, or `nil` if the key is missing or the cast fails.
    func require<T>(_ key: String) -> T? {
        guard let value = self[key] as? T else {
            DIGraphShared.shared.logger.error("Missing or invalid value for key: \(key) in: \(self)")
            return nil
        }
        return value
    }
}

/// A setting: its key in settings.json and the value it has while the file doesn't set it. Each setting is declared
/// once (`SettingKeys`), and the app, the daemon and the CLI all read it through that declaration.
public struct Setting<Value: SettingValue>: Sendable {
    public let key: String
    public let fallback: Value

    public init(_ key: String, _ fallback: Value) {
        self.key = key
        self.fallback = fallback
    }

    /// Reads a value from settings.json as this setting's type. It returns the fallback when there is no value, or when
    /// the value is of another type.
    public func read(_ stored: JSONValue?) -> Value { stored.flatMap(Value.init(setting:)) ?? fallback }
    /// Returns the setting's value in `settings` (the answer of `settings.get`).
    public func read(in settings: [String: JSONValue]) -> Value { read(settings[key]) }
}

extension SuggestCloud: SettingValue {}

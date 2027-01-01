/// A type a setting can hold, read from and written to settings.json.
public protocol SettingValue: Sendable {
    /// Returns nil when the stored value is of another type.
    init?(setting: JSONValue)
    var setting: JSONValue? { get }
}

extension Bool: SettingValue {
    public init?(setting: JSONValue) {
        guard let value = setting.bool else { return nil }
        self = value
    }
    public var setting: JSONValue? { .bool(self) }
}

extension String: SettingValue {
    public init?(setting: JSONValue) {
        guard let value = setting.string else { return nil }
        self = value
    }
    public var setting: JSONValue? { .string(self) }
}

/// An int or a double in settings.json. A whole number is written as an int, the way people type it.
extension Double: SettingValue {
    public init?(setting: JSONValue) {
        guard let value = setting.number else { return nil }
        self = value
    }
    public var setting: JSONValue? { rounded() == self && abs(self) < 1e15 ? .int(Int(self)) : .double(self) }
}

/// An array keeps the elements of the right type and leaves the others out.
extension Array: SettingValue where Element: SettingValue {
    public init?(setting: JSONValue) {
        guard let values = setting.array else { return nil }
        self = values.compactMap(Element.init(setting:))
    }
    public var setting: JSONValue? { .array(compactMap(\.setting)) }
}

/// For a setting whose absence has its own meaning.
extension Optional: SettingValue where Wrapped: SettingValue {
    public init?(setting: JSONValue) {
        guard let value = Wrapped(setting: setting) else { return nil }
        self = value
    }
    public var setting: JSONValue? { self?.setting }
}

/// A setting that holds one of a few words, read as the case: a word it doesn't know reads as the fallback, as a value
/// of another type does.
extension SettingValue where Self: RawRepresentable, RawValue == String {
    public init?(setting: JSONValue) {
        guard let value = setting.string.flatMap(Self.init(rawValue:)) else { return nil }
        self = value
    }
    public var setting: JSONValue? { .string(rawValue) }
}

extension JSONValue: SettingValue {
    public init?(setting: JSONValue) { self = setting }
    public var setting: JSONValue? { self }
}

import Foundation

public enum EditorFontSizeValidator {
    public static let minimum = 11.0
    public static let maximum = 24.0
    public static let defaultSize = 14.0

    public static func clamped(_ value: Double) -> Double {
        min(max(value, minimum), maximum)
    }
}

public enum UIFontSizeValidator {
    public static let minimum = 11.0
    public static let maximum = 18.0
    public static let defaultSize = 13.0

    public static func clamped(_ value: Double) -> Double {
        min(max(value, minimum), maximum)
    }
}

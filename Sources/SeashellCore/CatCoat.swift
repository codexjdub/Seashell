import Foundation

/// The notes cat's coat, chosen as you adopt it and later in Settings.
public enum CatCoat: String, CaseIterable, Sendable {
    case grayTabby, ginger, calico, tuxedo, black, white

    public static let standard = CatCoat.grayTabby

    public var name: String {
        switch self {
        case .grayTabby: "Gray tabby"
        case .ginger: "Ginger"
        case .calico: "Calico"
        case .tuxedo: "Tuxedo"
        case .black: "Black"
        case .white: "White"
        }
    }
}

/// The notes cat's name, as you typed it but tidied: one line, no spaces
/// around it, and short enough for a tooltip. Empty if it has none.
public enum CatName {
    public static let longest = 24

    public static func tidy(_ typed: String) -> String {
        let words = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(longest)).trimmingCharacters(in: .whitespaces)
    }
}

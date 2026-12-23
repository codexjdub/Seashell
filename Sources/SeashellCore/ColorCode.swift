import Foundation

/// A color written as web pages and design apps do, `#FF7A59`: a stashed text
/// that is nothing else shows as that color.
public struct ColorCode: Equatable, Sendable {
    /// 0 to 1, in sRGB.
    public let red, green, blue, alpha: Double

    /// Nil unless `text` is one color code and nothing more, but for white
    /// space around it: `#` and 6 digits, or 8 with the opacity last. The
    /// short forms (`#F75`, `#F75C`) look like an issue's number when they're
    /// all numerals, so `#482` isn't a color; one numeral repeated is (`#333`).
    public init?(_ text: String) {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Not a long text's worth of digits: this runs for every text tile.
        guard code.hasPrefix("#"), code.utf8.count <= 9 else { return nil }
        var digits = code.utf8.dropFirst().compactMap(Self.value)
        guard digits.count == code.utf8.count - 1 else { return nil }
        if digits.count == 3 || digits.count == 4 {
            guard digits.contains(where: { $0 > 9 }) || (digits.count == 3 && Set(digits).count == 1) else { return nil }
            digits = digits.flatMap { [$0, $0] }
        }
        guard digits.count == 6 || digits.count == 8 else { return nil }
        let parts = stride(from: 0, to: digits.count, by: 2).map { Double(digits[$0] * 16 + digits[$0 + 1]) / 255 }
        red = parts[0]
        green = parts[1]
        blue = parts[2]
        alpha = parts.count > 3 ? parts[3] : 1
    }

    /// Whether black words read better on it than white ones, by the
    /// contrast web pages are held to (WCAG), as it looks over `behind`, a
    /// grey from 0 to 1.
    public func suitsDarkText(over behind: Double) -> Bool {
        func linear(_ part: Double) -> Double {
            let shown = part * alpha + behind * (1 - alpha)
            return shown <= 0.04045 ? shown / 12.92 : pow((shown + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05)
    }

    private static func value(_ digit: UInt8) -> Int? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): Int(digit - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"): Int(digit - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): Int(digit - UInt8(ascii: "A")) + 10
        default: nil
        }
    }
}

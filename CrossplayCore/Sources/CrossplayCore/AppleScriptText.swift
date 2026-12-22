import Foundation

/// Builds AppleScript source fragments from untrusted text.
public enum AppleScriptText {
    /// A player position as an AppleScript number, independent of the user's locale and never negative.
    public static func seconds(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), max(0, value))
    }

    /// Returns `s` as a double-quoted AppleScript string literal, escaping `\` and `"`.
    public static func literal(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            default: out.unicodeScalars.append(ch)
            }
        }
        out += "\""
        return out
    }
}

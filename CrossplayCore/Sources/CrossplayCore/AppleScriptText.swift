/// Builds AppleScript source fragments from untrusted text.
public enum AppleScriptText {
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

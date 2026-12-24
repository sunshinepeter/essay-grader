import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

enum FS {
    static let bg = Color(hex: 0xF5F6F7)
    static let card = Color.white
    static let fill = Color(hex: 0xF2F3F5)
    static let text = Color(hex: 0x1F2329)
    static let text2 = Color(hex: 0x646A73)
    static let text3 = Color(hex: 0x8F959E)
    static let border = Color(hex: 0xE5E6EB)
    static let primary = Color(hex: 0x3370FF)
    static let primarySoft = Color(hex: 0xEEF3FF)
    static let success = Color(hex: 0x17A637)
    static let successSoft = Color(hex: 0xE8F7EC)
    static let warning = Color(hex: 0xE67E00)
    static let warningSoft = Color(hex: 0xFFF4E5)
    static let danger = Color(hex: 0xE5484D)
    static let dangerSoft = Color(hex: 0xFDECEC)
    static let purple = Color(hex: 0x7F3BF5)
    static let purpleSoft = Color(hex: 0xF2EBFF)
    static let cyan = Color(hex: 0x0FB5D6)
    static let cyanSoft = Color(hex: 0xE6F8FC)
}

func fmtDate(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "—" }
    var date: Date?

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    date = iso.date(from: raw)
    if date == nil {
        iso.formatOptions = [.withInternetDateTime]
        date = iso.date(from: raw)
    }
    if date == nil {
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"] {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = TimeZone(secondsFromGMT: 0)
            parser.dateFormat = format
            if let parsed = parser.date(from: raw) {
                date = parsed
                break
            }
        }
    }
    guard let parsed = date else {
        return String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ")
    }
    let out = DateFormatter()
    out.locale = Locale(identifier: "zh_CN")
    out.dateFormat = "yyyy-MM-dd HH:mm"
    return out.string(from: parsed)
}

func fmtCNY(_ value: Double?, digits: Int = 2) -> String {
    let n = value ?? 0
    return String(format: "¥%.\(digits)f", n)
}

func fmtTokens(_ value: Int) -> String {
    if value >= 1_000_000 { return String(format: "%.2fM", Double(value) / 1_000_000) }
    if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
    return "\(value)"
}

func fmtBytes(_ bytes: Int) -> String {
    let value = Double(bytes)
    if value < 1024 { return "\(bytes) B" }
    if value < 1024 * 1024 { return String(format: "%.1f KB", value / 1024) }
    if value < 1024 * 1024 * 1024 { return String(format: "%.1f MB", value / 1024 / 1024) }
    return String(format: "%.2f GB", value / 1024 / 1024 / 1024)
}

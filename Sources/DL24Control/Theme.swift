import SwiftUI

/// Colours and fonts. A dark navy bench look with one colour per quantity.
enum Theme {
    static func rgb(_ hex: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255, opacity: a)
    }

    static let background = LinearGradient(colors: [rgb(0x08122A), rgb(0x10264A), rgb(0x0B1B38)],
                                           startPoint: .top, endPoint: .bottom)
    static let sidebar = rgb(0x05080F)
    static let panel = rgb(0x1A2436, 0.92)
    static let panelLine = rgb(0x3A4A66)
    static let text = Color.white
    static let dim = rgb(0xA8B4C8)

    static let volt = rgb(0x2EE59D)
    static let curr = rgb(0x34D3F5)
    static let power = rgb(0xFF4D8D)
    static let res = rgb(0xE779F5)
    static let energy = rgb(0xF5D33C)
    static let capacity = rgb(0x3CD6C8)
    static let temp = rgb(0xFF9F43)
    static let ok = rgb(0x2DBE60)
    static let off = rgb(0x4A5568)
    static let danger = rgb(0xE5484D)

    static func tile(_ m: String) -> Color {
        switch m {
        case "CC": rgb(0xC8372D)
        case "CV": rgb(0x0E7C5A)
        case "CR": rgb(0x9B4FC0)
        case "CP": rgb(0x34465E)
        case "Settings": rgb(0x1FA58A)
        case "BRT": rgb(0xB64B5C)
        case "PT": rgb(0x7A4CC2)
        case "CT": rgb(0x3FA66E)
        case "CDC": rgb(0xB8B83A)
        default: rgb(0x9C7FC0)
        }
    }

    static func digits(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

struct Panel<Content: View>: View {
    var tint: Color = Theme.panelLine
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.55), lineWidth: 1))
    }
}

/// Number formatting with a fixed width, like the load's own display.
func fmt(_ v: Double?, _ decimals: Int, width: Int = 0) -> String {
    guard let v, v.isFinite else { return "—" }
    let s = String(format: "%0\(width).\(decimals)f", v)
    return s
}

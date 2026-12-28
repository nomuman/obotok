import SwiftUI

enum AppTheme: String, CaseIterable {
    case classic, lavender, strawberry, soda

    static let key = "appTheme"

    var title: String {
        switch self {
        case .classic: "クラシック"
        case .lavender: "星のラベンダー"
        case .strawberry: "いちごミルク"
        case .soda: "月のソーダ"
        }
    }

    var alternateIcon: String? { self == .classic ? nil : "AppIcon" + rawValue.capitalized }
    var preview: String { rawValue.capitalized + "Preview" }

    func asset(_ name: String) -> String {
        self == .classic ? name : rawValue.capitalized + name
    }
}

extension EnvironmentValues {
    @Entry var appTheme: AppTheme = .classic
}

struct Paper: ShapeStyle {
    private let classic, lavender, strawberry, soda: Color

    private init(_ classic: Color, _ lavender: Color, _ strawberry: Color, _ soda: Color) {
        self.classic = classic
        self.lavender = lavender
        self.strawberry = strawberry
        self.soda = soda
    }

    func color(for theme: AppTheme) -> Color {
        switch theme {
        case .classic: classic
        case .lavender: lavender
        case .strawberry: strawberry
        case .soda: soda
        }
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        color(for: environment.appTheme)
    }

    private static func color(_ light: Int, _ dark: Int? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? (dark ?? light) : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    struct Desk: ShapeStyle {
        func resolve(in environment: EnvironmentValues) -> LinearGradient {
            let colors: [Color] = switch environment.appTheme {
            case .classic: [Color("Desk"), Color("Desk")]
            case .lavender: [color(0xD9E6FF, 0x272344), color(0xD9CBFF, 0x443063), color(0xF7D9F5, 0x4D335C)]
            case .strawberry: [color(0xFFE3D2, 0x462437), color(0xFFC6DB, 0x5C2B47), color(0xFFDEDF, 0x562931)]
            case .soda: [color(0xCEDCFF, 0x17274B), color(0xB8E6FF, 0x233C64), color(0xC6F7EE, 0x194259)]
            }
            return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: UnitPoint(x: 0.9, y: 0.55))
        }
    }

    static let desk = Desk()
    static let chalk = Paper(color(0xFFFDF4, 0xFFFAE9), color(0x392652, 0xFEF7FF), color(0x55263D, 0xFFF5F8), color(0x1B395D, 0xEFF9FF))
    static let onDesk = Paper(color(0xC8DFD6), color(0x53416D, 0xE7D7FB), color(0x714054, 0xFFD8E4), color(0x365576, 0xC7E5FF))
    static let sun = Paper(.shutter, color(0xFFAED8, 0xFFB5D9), color(0xFFADBD, 0xFFAFCA), color(0xA7EEE3, 0x8FE6DA))
    static let print = Paper(color(0x143C33), color(0x491F4C), color(0x531B37, 0x5A1835), color(0x143951, 0x15354B))
    static let marker = Paper(.shutter, color(0xFFB1D7, 0x95517F), color(0xFFABC1, 0x984762), color(0xFFF1A8, 0x386D79))
    static let tag = Paper(.shutter, color(0xBF487F, 0xFFB7D7), color(0xC63765, 0xFFA0C2), color(0x4771C4, 0xFFE4A7))
    static let gold = Paper(color(0xDDA70D), tag.lavender, tag.strawberry, tag.soda)
    static let tint = Paper(Color("Ink"), color(0x73529C, 0xDBC3FF), color(0xA83C5D, 0xFFB4CD), color(0x2D638B, 0x9EDBFA))
    static let page = Paper(color(0xF7F4EA, 0x182825), color(0xFBF8FF, 0x261F36), color(0xFFF9F7, 0x301F2B), color(0xF6FBFF, 0x162738))
    static let sheet = Paper(color(0xFFFDF7, 0x263832), color(0xFFFFFF, 0x342C47), color(0xFFFFFF, 0x402C38), color(0xFFFFFF, 0x20374C))
    static let ink = Paper(color(0x133B32, 0xF4F0DF), color(0x392849, 0xF9F2FF), color(0x502738, 0xFFF0F6), color(0x203955, 0xF2FAFF))
    static let soft = Paper(color(0x586964, 0xACBFB5), color(0x6B5877, 0xD3C2E2), color(0x775361, 0xE7C7D1), color(0x50677E, 0xB9D9E8))
    static let rule = Paper(color(0xD3D5C9, 0x3D524A), color(0xE6DDEE, 0x51435E), color(0xF1D9DD, 0x65404C), color(0xD7E6F3, 0x355064))
    static let highlight = Paper(color(0xFFDF60, 0x76611A), color(0xFFCAE0, 0x764165), color(0xFFBFCC, 0x843958), color(0xB1F1EA, 0x256365))
    static let folder = Paper(color(0xF8F5EB, 0xEBE2CA), color(0xFFFBFF, 0x261F36), color(0xFFFBFA, 0x301F2B), color(0xF8FDFF, 0x162738))
    static let folderInk = Paper(color(0x123D34, 0x17352E), color(0x382949, 0xF9F2FF), ink.strawberry, color(0x213D5B, 0xF2FAFF))
    static let folderSoft = Paper(color(0x52645F, 0x4A5B51), color(0x695873, 0xD3C2E2), soft.strawberry, soft.soda)
    static let folderRule = Paper(color(0xDBDACF, 0xC9C5AD), rule.lavender, rule.strawberry, rule.soda)
    static let shutterRing = Paper(folderInk.classic, color(0x7854AB, 0xC4A5F5), color(0xAC425F, 0xE397AF), color(0x38679D, 0x8ACDE5))
    static let badge = Paper(print.classic, color(0x543770, 0x594073), color(0x75334E, 0x74304A), color(0x2A5278, 0x32587A))
    static let camera = Paper(color(0x092825), color(0x29213F), color(0x3A2030), color(0x172B46))
    static let cameraText = Paper(chalk.classic, .white, .white, .white)
    static let clear = Paper(.clear, .clear, .clear, .clear)
    static let frame = color(0xFFFEF9, 0xF7F2E4)
    static let danger = color(0x9A332D, 0xFFBDA6)
}

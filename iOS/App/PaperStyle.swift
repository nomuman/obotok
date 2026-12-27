import SwiftUI

enum Paper {
    private static func color(_ light: Int, _ dark: Int? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? (dark ?? light) : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let desk = color(0x074C42, 0x073F38)
    static let chalk = color(0xFFFDF4, 0xFFFAE9)
    static let onDesk = color(0xC8DFD6)
    static let sun = Color.shutter
    static let gold = color(0xDDA70D)
    static let print = color(0x143C33)
    static let cream = color(0xFFF9E7)
    static let page = color(0xF7F4EA, 0x182825)
    static let sheet = color(0xFFFDF7, 0x263832)
    static let ink = color(0x133B32, 0xF4F0DF)
    static let soft = color(0x586964, 0xACBFB5)
    static let rule = color(0xD3D5C9, 0x3D524A)
    static let highlight = color(0xFFDF60, 0x76611A)
    static let danger = color(0x9A332D, 0xFFBDA6)
    static let folder = color(0xF8F5EB, 0xEBE2CA)
    static let frame = color(0xFFFEF9, 0xF7F2E4)
    static let folderInk = color(0x123D34, 0x17352E)
    static let folderSoft = color(0x52645F, 0x4A5B51)
    static let folderRule = color(0xDBDACF, 0xC9C5AD)
}

extension Font {
    static func seed(_ size: CGFloat, relativeTo style: TextStyle = .body, weight: Weight = .regular) -> Font {
        let bold = weight == .semibold || weight == .bold || weight == .heavy
        return .custom(bold ? "LINESeedJPApp_TTF-Bold" : "LINESeedJPApp_TTF-Regular", size: size, relativeTo: style)
    }
}

struct Ribbon: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: rect.origin)
            path.addLine(to: CGPoint(x: rect.maxX, y: 0))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.height * 0.75))
            path.addLine(to: CGPoint(x: 0, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

struct Marker: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addLines([(0.01, 0.35), (0.43, 0.15), (0.84, 0.28), (1, 0.18), (0.99, 0.78),
                           (0.75, 0.74), (0.55, 0.67), (0.27, 0.94), (0, 0.8)].map {
                CGPoint(x: $0.0 * rect.width, y: $0.1 * rect.height)
            })
            path.closeSubpath()
        }
    }
}

extension View {
    func marked(_ color: Color = Paper.sun, height: CGFloat = 9, offset: CGFloat = 1) -> some View {
        background(alignment: .bottom) {
            Marker().fill(color).frame(height: height).rotationEffect(.degrees(-1.2))
                .offset(y: offset).accessibilityHidden(true)
        }
    }

    func sheetEdge() -> some View {
        background {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22)
                .fill(Paper.page).padding(.bottom, -1500)
        }
        .foregroundStyle(Paper.ink)
        .tint(Paper.ink)
    }

    func iconTarget(_ size: CGFloat = 20) -> some View {
        font(.system(size: size, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    func photoCorners(angle: Double = 0, border: CGFloat = 4) -> some View {
        padding(border).background(Paper.frame)
            .shadow(color: .black.opacity(0.15), radius: 1.1, y: 1)
            .shadow(color: .black.opacity(0.10), radius: 4, y: 3)
            .rotationEffect(.degrees(angle))
    }

    func expandBadge() -> some View {
        overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Paper.chalk).frame(width: 35, height: 35)
                .background(Paper.print.opacity(0.82), in: Circle())
                .padding(10).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

struct PaperButton: ButtonStyle {
    var outlined = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.seed(.body, weight: .bold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(outlined ? Paper.ink : Paper.page)
            .background(outlined ? .clear : Paper.ink, in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                if outlined { RoundedRectangle(cornerRadius: 13).stroke(Paper.ink) }
            }
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : (configuration.isPressed ? 0.74 : 1))
    }
}

struct BrandBar<Actions: View>: View {
    let family: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Circle().strokeBorder(Paper.chalk, lineWidth: 5).frame(width: 31, height: 31)
                    Ribbon().fill(Paper.sun).frame(width: 8, height: 18).offset(x: -6, y: -2)
                }
                Text("botok").font(.seed(31, relativeTo: .title, weight: .heavy)).tracking(-1.5)
                    .dynamicTypeSize(.large)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Obotok").accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: family) { Image(systemName: "person.2").iconTarget(21) }
                .accessibilityLabel("家族")
            Menu(content: actions) { Image(systemName: "ellipsis").iconTarget(22) }
                .accessibilityLabel("取り込みと設定")
        }
        .buttonStyle(.plain).foregroundStyle(Paper.chalk).tint(Paper.chalk)
        .padding(.leading, 24).padding(.trailing, 12).frame(height: 56)
    }
}

struct PageHeader<Title: View, Actions: View>: View {
    @Environment(\.dismiss) private var dismiss
    var close = false
    @ViewBuilder let title: () -> Title
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: {
                Image(systemName: close ? "xmark" : "chevron.left").iconTarget(19)
            }
            .accessibilityLabel(close ? "閉じる" : "戻る")
            title()
                .font(.seed(.headline, weight: .bold)).lineLimit(2)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityAddTraits(.isHeader)
            actions().frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).frame(minHeight: 54)
    }
}

enum PrintDate {
    static func month(_ date: Date) -> String {
        let cal = ArchiveText.calendar
        return "\(cal.component(.year, from: date))年\(cal.component(.month, from: date))月"
    }

    static func day(_ date: Date, year: Bool = false) -> String {
        let cal = ArchiveText.calendar
        let prefix = year ? "\(cal.component(.year, from: date))年" : ""
        return prefix + "\(cal.component(.month, from: date))月\(cal.component(.day, from: date))日"
    }

    static func weekday(_ date: Date) -> String {
        ["日", "月", "火", "水", "木", "金", "土"][ArchiveText.calendar.component(.weekday, from: date) - 1]
    }

    static func dated(_ date: Date, year: Bool = false) -> String {
        "\(day(date, year: year))（\(weekday(date))）"
    }

    static func recorded(_ date: Date) -> String {
        day(date, year: !ArchiveText.calendar.isDate(date, equalTo: .now, toGranularity: .year))
    }

    static func time(_ date: Date) -> String {
        let cal = ArchiveText.calendar
        return String(format: "%d:%02d", cal.component(.hour, from: date), cal.component(.minute, from: date))
    }
}

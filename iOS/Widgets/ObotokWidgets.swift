import AppIntents
import SwiftUI
import WidgetKit

@main
struct ObotokWidgets: WidgetBundle {
    var body: some Widget {
        CaptureWidget()
        DueWidget()
        CaptureControl()
    }
}

private struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Obotok.CaptureControl") {
            ControlWidgetButton(action: ObotokCaptureIntent()) {
                Label("撮る", systemImage: "camera.fill")
            }
        }
        .displayName("Obotok で撮る")
        .description("ロック中も写真を撮れます。")
    }
}

// Actions only. A widget snapshot must never contain a document, even briefly.
private struct Actions: TimelineEntry {
    let date = Date()
}

private struct ActionProvider: TimelineProvider {
    func placeholder(in context: Context) -> Actions { Actions() }

    func getSnapshot(in context: Context, completion: @escaping (Actions) -> Void) {
        completion(Actions())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Actions>) -> Void) {
        completion(Timeline(entries: [Actions()], policy: .never))
    }
}

private struct CaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Obotok.Actions", provider: ActionProvider()) { _ in
            CaptureActions()
                .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
        }
        .configurationDisplayName("撮る・探す")
        .description("カメラを開きます。ホーム画面の中サイズでは、検索や期限、共有も開けます。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}

private struct CaptureActions: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private let font = Font.custom("LINESeedJPApp_TTF-Regular", size: 16, relativeTo: .body)

    private var shutter: some View {
        VStack(spacing: 7) {
            Image(systemName: "camera.fill")
                .font(.system(size: 38))
                .widgetAccentable()
            Text("撮る").font(font)
        }
        .foregroundStyle(scheme == .dark ? Color(red: 0.66, green: 0.90, blue: 0.82)
                                        : Color(red: 0.07, green: 0.32, blue: 0.29))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Obotok で撮る")
    }

    @ViewBuilder
    private func action(_ text: String, _ symbol: String, _ route: String) -> some View {
        if let url = URL(string: "obotok://" + route) {
            Link(destination: url) {
                HStack(spacing: 10) {
                    Image(systemName: symbol).frame(width: 22)
                    Text(text).font(font).lineLimit(1).minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
    }

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                HStack(spacing: 18) {
                    shutter
                    Divider()
                    VStack(spacing: 0) {
                        action("探す", "magnifyingglass", "search")
                        action("期限", "calendar", "due")
                        action("共有", "person.2", "family")
                    }
                }
            case .accessoryCircular:
                Image(systemName: "camera.fill")
                    .font(.title)
                    .accessibilityLabel("Obotok で撮る")
            case .accessoryInline:
                Label("Obotok で撮る", systemImage: "camera.fill")
            case .accessoryRectangular:
                Label("撮ったものを探す", systemImage: "magnifyingglass")
                    .font(font)
            default:
                shutter
            }
        }
        .widgetURL(URL(string: family == .accessoryRectangular ? "obotok://search" : "obotok://capture"))
    }
}

private struct DueEntry: TimelineEntry {
    let date: Date
    let week: [Int]?
}

private struct DueProvider: TimelineProvider {
    func placeholder(in context: Context) -> DueEntry {
        DueEntry(date: Date(), week: [1, 0, 2, 0, 0, 1, 0])
    }

    func getSnapshot(in context: Context, completion: @escaping (DueEntry) -> Void) {
        let date = Date()
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(DueEntry(date: date, week: ObotokWidgetSnapshot.read()?.week(on: date)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DueEntry>) -> Void) {
        let date = Date()
        let stored = ObotokWidgetSnapshot.read()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date))
        let entries = [date, tomorrow].compactMap { $0 }.map { DueEntry(date: $0, week: stored?.week(on: $0)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private struct DueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ObotokWidgetSnapshot.kind, provider: DueProvider()) { entry in
            DueView(entry: entry)
                .widgetURL(URL(string: "obotok://due"))
                .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
        }
        .configurationDisplayName("今日から7日間の期限")
        .description("今日の件数と、今日を含む7日間の合計を表示します。追加したら一度Obotokを開いてください。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DueView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DueEntry
    private let typeface = "LINESeedJPApp_TTF-Regular"

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("今日の期限")
                .font(.custom(typeface, size: 15, relativeTo: .subheadline))
                .foregroundStyle(.secondary)
            if let week = entry.week, let today = week.first {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(today)).font(.custom(typeface, size: 34, relativeTo: .largeTitle))
                    Text("件")
                    if family == .systemMedium {
                        Spacer()
                        Text("7日間で\(week.reduce(0, +))件").foregroundStyle(.secondary)
                    }
                }
                .privacySensitive()
                if family == .systemMedium {
                    HStack(spacing: 2) {
                        ForEach(week.indices, id: \.self) { index in
                            if let day = Calendar.current.date(byAdding: .day, value: index, to: entry.date) {
                                VStack(spacing: 2) {
                                    Text(day, format: .dateTime.weekday(.abbreviated).locale(Locale(identifier: "ja_JP")))
                                        .font(.custom(typeface, size: 12, relativeTo: .caption))
                                        .foregroundStyle(.secondary)
                                    Text(week[index] > 0 ? String(week[index]) : "–")
                                        .privacySensitive()
                                }
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                } else {
                    Text("7日間で\(week.reduce(0, +))件").privacySensitive()
                }
            } else {
                Text("Obotokを開いて更新")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.custom(typeface, size: 15, relativeTo: .body))
        .minimumScaleFactor(0.65)
        .lineLimit(1)
    }
}

import SwiftUI

struct FeaturedRecord: View {
    let record: CaptureRecord
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        let page = record.deadlineReference?.page ?? record.pages.first
        let action = record.preparationTitle
        NavigationLink(value: ArchiveRoute.record(record.id, page: page?.id)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    Ribbon().fill(Paper.sun).frame(width: 12, height: 18)
                    if record.isPinned { Image(systemName: "pin.fill").accessibilityLabel("ピン留め") }
                    Text(action == nil ? store.category(for: record).label : record.title)
                        .font(.seed(.subheadline, weight: .medium)).lineLimit(stacked ? nil : 2)
                }.foregroundStyle(Paper.onDesk)
                headline(action ?? record.title)
                    .font(.seed(32, relativeTo: .largeTitle, weight: .bold))
                    .tracking(-0.4).padding(.top, 14)
                if stacked, let page {
                    PagePhoto(page: page, placement: .feature, line: record.preparationLine)
                        .frame(width: 156, height: 130).photoCorners(angle: 4).padding(.top, 20)
                }
                summary.padding(.top, 17)
            }
            .foregroundStyle(Paper.chalk)
            .multilineTextAlignment(.leading)
            .padding(.leading, 24).padding(.trailing, stacked ? 24 : 8)
            .padding(.top, 21).padding(.bottom, 28)
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                stacked ? width : width * 0.635
            }
            .frame(maxWidth: .infinity, minHeight: 232, alignment: .leading)
            .background(alignment: .trailing) {
                if !stacked, let page {
                    PagePhoto(page: page, placement: .feature, line: record.preparationLine)
                        .frame(width: 190, height: 186)
                        .padding(2).background(Paper.cream)
                        .shadow(color: .black.opacity(0.24), radius: 14, y: 10)
                        .rotationEffect(.degrees(10)).offset(x: 67, y: 15)
                        .overlay(alignment: .bottomTrailing) {
                            if record.preparationLine?.contains("牛乳パック") == true {
                                MilkCarton().frame(width: 91, height: 91).offset(x: -18, y: 19)
                            }
                        }
                }
            }
            .clipped().contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(record.isPinned ? "ピンを外す" : "ピン留め", systemImage: record.isPinned ? "pin.slash" : "pin") {
                Task { await store.togglePin(record.id) }
            }
        }
    }

    @ViewBuilder private func headline(_ value: String) -> some View {
        if !stacked, let split = value.firstIndex(of: "を"), value.count <= 15,
           value[...split].count <= 8, value.index(after: split) < value.endIndex {
            VStack(alignment: .leading, spacing: -6) {
                Text(String(value[...split])).lineLimit(1).minimumScaleFactor(0.66)
                Text(String(value[value.index(after: split)...])).lineLimit(1).minimumScaleFactor(0.66).marked()
            }
        } else {
            Text(value)
                .lineLimit(stacked ? nil : 3)
                .minimumScaleFactor(stacked ? 1 : 0.78)
                .marked()
        }
    }

    private var summary: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            if let date = record.widgetDeadline, let label = record.deadlineCandidate?.label {
                Text(PrintDate.dated(date)).font(.seed(17, relativeTo: .headline, weight: .bold)).foregroundStyle(Paper.chalk)
                Text("\(label)候補")
            } else if let alarm = record.reminder {
                Text("\(PrintDate.recorded(alarm)) \(PrintDate.time(alarm))").foregroundStyle(Paper.chalk)
                Text(alarm <= .now ? "通知時刻を経過" : (store.scheduled.contains(record.id) ? "予約済み" : "予約未確認"))
            } else {
                Text(record.reviewMessage ?? "\(PrintDate.recorded(record.createdAt))に記録")
                if record.pages.count > 1 { Text("全\(record.pages.count)枚") }
            }
            if !stacked { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)) }
        }
        .font(.seed(14, relativeTo: .subheadline, weight: .medium))
        .foregroundStyle(Paper.onDesk)
        .lineLimit(stacked ? nil : 2).minimumScaleFactor(stacked ? 1 : 0.82)
    }
}

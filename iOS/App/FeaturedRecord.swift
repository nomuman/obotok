import SwiftUI

struct FeaturedRecord: View {
    let record: CaptureRecord
    var inFolder = false
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize >= .xxLarge }
    private var ink: Paper { inFolder ? Paper.folderInk : Paper.chalk }
    private var secondary: Paper { inFolder ? Paper.folderSoft : Paper.onDesk }

    var body: some View {
        let page = record.deadlineReference?.page ?? record.pages.first
        let action = record.preparationTitle
        let label = action == nil ? store.category(for: record).label : record.title
        let position = page.map(record.pagePosition) ?? ""
        NavigationLink(value: ArchiveRoute.record(record.id, page: page?.id)) {
            VStack(alignment: .leading, spacing: inFolder ? 14 : 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Ribbon().fill(inFolder ? Paper.gold : Paper.tag).frame(width: 12, height: 18)
                            if record.isPinned { PaperIcon(.pocketPin, size: 19, label: "ピン留め") }
                            ViewThatFits(in: .horizontal) {
                                if !stacked && !position.isEmpty {
                                    Text(label + "　" + position).fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(label).lineLimit(2)
                                    if !position.isEmpty { Text(position) }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            if inFolder { Spacer(minLength: 0) }
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                        }
                        .font(.seed(stacked ? .footnote : .subheadline)).foregroundStyle(secondary)
                        headline(action ?? record.archiveHeading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !inFolder, !stacked, let page {
                        PagePhoto(page: page, placement: .feature, line: record.preparationLine)
                            .aspectRatio(1, contentMode: .fit)
                            .containerRelativeFrame(.horizontal) { width, _ in width * 0.30 }
                            .photoCorners(border: 3)
                            .overlay(alignment: .bottomTrailing) { carton }
                    }
                }
                summary
                if inFolder || stacked, let page {
                    PagePhoto(page: page, placement: .full, line: record.preparationLine)
                        .frame(maxHeight: inFolder ? 274 : 180)
                        .photoCorners()
                        .overlay(alignment: .bottomTrailing) { carton }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
            }
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, inFolder ? 3 : 24)
            .padding(.top, inFolder ? 6 : 16).padding(.bottom, 24)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .contextMenu { RecordActions(record: record) }
    }

    @ViewBuilder private var carton: some View {
        if record.preparationLine?.contains("牛乳パック") == true {
            MilkCarton().frame(width: 60, height: 60).offset(x: 10, y: 16)
        }
    }

    @ViewBuilder private func headline(_ value: String) -> some View {
        if !inFolder, !stacked, let split = value.firstIndex(of: "を"), value.count <= 15,
           value[...split].count <= 8, value.index(after: split) < value.endIndex {
            VStack(alignment: .leading, spacing: -6) {
                Text(String(value[...split])).lineLimit(1).minimumScaleFactor(0.66)
                Text(String(value[value.index(after: split)...])).lineLimit(1).minimumScaleFactor(0.66).marked()
            }
            .font(.seed(32, relativeTo: .largeTitle, weight: .bold)).tracking(-0.4)
        } else {
            Text(value)
                .font(.seed(inFolder ? 24 : 32, relativeTo: inFolder ? .title2 : .largeTitle, weight: .bold))
                .tracking(-0.4).lineLimit(stacked ? nil : 3)
                .minimumScaleFactor(stacked ? 1 : 0.78)
                .marked()
        }
    }

    private var summary: some View {
        let alarm = record.reminder ?? record.notificationProposal
        return VStack(alignment: .leading, spacing: 5) {
            if let alarm {
                event(.pocketBell, date: alarm, time: true, label: store.reminderStatus(for: record).summary)
            }
            if let date = record.widgetDeadline, let candidate = record.deadlineCandidate {
                event(.pocketCalendar, date: date, time: false, label: candidate.candidateTitle)
            } else if let review = record.reviewMessage {
                HStack(spacing: 6) {
                    if record.isCompleted { PaperIcon(.pocketCheck, size: 21) }
                    Text(review)
                }
            } else if alarm == nil && !inFolder {
                Text("\(PrintDate.recorded(record.createdAt))に記録")
            }
        }
        .font(.seed(.subheadline)).foregroundStyle(secondary)
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func event(_ icon: PocketIcon, date: Date, time: Bool, label: String) -> some View {
        let day = PrintDate.recorded(date) + "（\(PrintDate.weekday(date))）"
        if stacked {
            VStack(alignment: .leading, spacing: 0) {
                Label { Text(label) } icon: { PaperIcon(icon, size: 24) }.font(.seed(.footnote))
                Text(day).foregroundStyle(ink)
                if time { Text(PrintDate.time(date)).font(.seed(.body, weight: .bold)).foregroundStyle(ink) }
            }
            .accessibilityElement(children: .combine)
        } else {
            let stamp = day + (time ? " " + PrintDate.time(date) : "")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                PaperIcon(icon, size: 20)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        Text(stamp).fixedSize().foregroundStyle(ink)
                        Spacer(minLength: 8)
                        Text(label).font(.seed(14, relativeTo: .subheadline)).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stamp).foregroundStyle(ink)
                        Text(label)
                    }
                }
            }
        }
    }
}

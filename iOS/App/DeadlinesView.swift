import SwiftUI

struct DeadlinesView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let capture: () -> Void
    let showArchive: () -> Void

    var body: some View {
        let list = DeadlineList(store.records, now: .now, calendar: ArchiveText.calendar)
        VStack(spacing: 0) {
            PageHeader {
                Text("期限")
            } actions: {
                NavigationLink(value: ArchiveRoute.search) {
                    PaperIcon(.pocketSearch, size: 29).iconTarget()
                }.accessibilityLabel("探す")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !store.ready {
                        ProgressView("読み込み中").frame(maxWidth: .infinity)
                    } else if list.isEmpty {
                        empty
                    }
                    ForEach(Array(list.upcoming.enumerated()), id: \.element.id) { index, record in
                        if let date = record.nextEvent(after: .now, calendar: ArchiveText.calendar) {
                            let previous = index > 0 ? list.upcoming[index - 1] : nil
                            let lastDate = previous?.nextEvent(after: .now, calendar: ArchiveText.calendar)
                            if lastDate.map({ PrintDate.month($0) }) != PrintDate.month(date) {
                                month(date)
                            }
                            DeadlineSpread(record: record, month: date)
                        }
                    }
                    if !list.review.isEmpty {
                        section("写真で確認", records: list.review)
                    }
                    if !list.past.isEmpty {
                        section("過ぎた日付", records: list.past)
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 26)
            }
            .defaultScrollAnchor(list.isEmpty && !typeSize.isAccessibilitySize ? .center : .top, for: .alignment)
        }
        .foregroundStyle(Paper.ink).tint(Paper.ink)
        .background(Paper.page)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func month(_ date: Date) -> some View {
        let cal = ArchiveText.calendar
        return HStack(alignment: .center, spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(String(cal.component(.year, from: date)))
                Text("年").font(.seed(.title2, weight: .bold)).padding(.trailing, 6)
                Text(String(cal.component(.month, from: date)))
                Text("月").font(.seed(.title2, weight: .bold))
            }
            .font(.seed(38, relativeTo: .largeTitle, weight: .bold)).tracking(-1.3)
            .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
            .accessibilityElement(children: .ignore).accessibilityLabel(PrintDate.month(date))
            .accessibilityAddTraits(.isHeader)
            Rectangle().fill(Paper.ink).frame(height: 1)
        }
        .padding(.top, 12)
    }

    @ViewBuilder private func section(_ title: String, records: [CaptureRecord]) -> some View {
        Rectangle().fill(Paper.ink).frame(height: 1.5).padding(.top, 18)
        HStack {
            Text(title).font(.seed(.body, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if records.allSatisfy({ $0.reminder == nil }) {
                Text("期限の通知なし").font(.seed(14, relativeTo: .subheadline)).foregroundStyle(Paper.soft)
            }
        }.padding(.top, 20).padding(.bottom, 9)
        ForEach(records) { record in
            let ref = record.deadlineReference
            NavigationLink(value: ArchiveRoute.record(record.id, page: ref?.page.id)) {
                HStack(spacing: 13) {
                    if let page = ref?.page ?? record.pages.first {
                        PageThumbnail(page: page).frame(width: 52, height: 52)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.title).font(.seed(.callout, weight: .bold)).tracking(-0.35)
                        Group {
                            if let ref {
                                let other = record.dates.count - 1
                                Text(ref.date.source + (other > 0 ? "　ほか\(other)件" : ""))
                            }
                            if record.superseded == true { Text("変更のお知らせあり") }
                            if let alarm = record.reminder {
                                Text("\(ReminderStatus.elapsed.rawValue)　\(PrintDate.dated(alarm, year: true)) \(PrintDate.time(alarm))")
                            }
                        }
                        .font(.seed(.footnote)).foregroundStyle(Paper.soft)
                    }
                    if record.isPinned { PaperIcon(.pocketPin, size: 19, label: "ピン留め") }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium))
                }
                .padding(.vertical, 12).frame(minHeight: 82)
                .overlay(alignment: .bottom) { Rectangle().fill(Paper.rule).frame(height: 1) }
                .contentShape(Rectangle()).accessibilityElement(children: .combine)
            }
            .buttonStyle(PressStyle())
            .contextMenu { RecordActions(record: record) }
        }
    }

    @ViewBuilder private var empty: some View {
        if store.records.isEmpty {
            ArchivePrompt(image: .deskCalendar, title: "まだ写真がありません",
                          message: "おたよりを撮ると、提出期限や持参日の候補をここで確認できます。",
                          button: "おたよりを撮る", icon: PaperIcon(.pocketCamera, size: 26), action: capture)
        } else if store.records.contains(where: { !$0.isCompleted && $0.isProcessing }) {
            ProgressView("写真の文字を読み取り中です。期限が見つかると、ここに表示されます。")
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        } else {
            let finished = store.records.allSatisfy(\.isCompleted)
            ArchivePrompt(image: .deskCalendar, title: finished ? "すべての記録が完了しました" : "表示する期限はありません",
                          message: finished ? "完了した記録は「撮ったもの」で見られます。" : "日付のない写真でも、「撮ったもの」から開いて通知の日時を選べます。",
                          button: "すべての写真を見る", icon: PaperIcon(.pocketTray, size: 26), action: showArchive)
        }
    }
}

private struct DeadlineSpread: View {
    let record: CaptureRecord
    let month: Date
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Event {
        let date: Date
        let icon: PocketIcon
        let label: String
        let title: String
        var marked = false
    }

    private var events: [Event] {
        var rows = [Event]()
        if let alarm = record.reminder ?? record.notificationProposal {
            let label = store.reminderStatus(for: record).summary
            rows.append(Event(date: alarm, icon: .pocketBell, label: "\(PrintDate.time(alarm))　\(label)",
                              title: record.preparationTitle ?? "写真を確認する", marked: alarm > .now))
        }
        if let date = record.widgetDeadline, let due = record.deadlineCandidate {
            rows.append(Event(date: date, icon: .pocketCalendar, label: due.candidateTitle,
                              title: record.bringTitle ?? due.source))
        }
        return rows.sorted { $0.date < $1.date }
    }

    var body: some View {
        let ref = record.deadlineReference
        let rows = events
        NavigationLink(value: ArchiveRoute.record(record.id, page: ref?.page.id)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 15) {
                    if record.isPinned { PaperIcon(.pocketPin, size: 19, label: "ピン留め") }
                    Text(record.title).font(.seed(18, relativeTo: .headline, weight: .bold))
                    Spacer(minLength: 0)
                    if let page = ref?.page ?? record.pages.first {
                        PageThumbnail(page: page).frame(width: 54, height: 54)
                            .photoCorners(border: 1).padding(.trailing, 5)
                    }
                }.padding(.bottom, 4)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, event in
                    row(event, previous: index > 0, next: index < rows.count - 1)
                }
                if record.widgetDeadline == nil, let ref {
                    Text((record.reviewMessage ?? "写真で確認") + "　" + ref.date.source)
                        .font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                }
            }
            .multilineTextAlignment(.leading).padding(.top, 20)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .contextMenu { RecordActions(record: record) }
    }

    private func row(_ event: Event, previous: Bool, next: Bool) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            if !stacked {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(ArchiveText.calendar.component(.day, from: event.date)))
                        .font(.seed(53, relativeTo: .largeTitle, weight: .semibold)).tracking(-2)
                    Text(PrintDate.weekday(event.date)).font(.seed(.callout, weight: .bold))
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 76, alignment: .leading)
            }
            PaperIcon(event.icon, size: 30)
                .frame(height: 40).background(Paper.page)
                .frame(maxHeight: stacked ? nil : .infinity)
                .background {
                    if !stacked {
                        VStack(spacing: 0) {
                            Rectangle().fill(previous ? Paper.rule : .clear)
                            Rectangle().fill(next ? Paper.rule : .clear)
                        }.frame(width: 1)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                if stacked || PrintDate.month(month) != PrintDate.month(event.date) {
                    Text(PrintDate.dated(event.date, year: true)).font(.seed(.subheadline, weight: .bold))
                }
                Text(event.label).font(.seed(14, relativeTo: .subheadline)).foregroundStyle(Paper.soft)
                Text(event.title).font(.seed(.body, weight: .bold)).tracking(-0.55)
                    .marked(event.marked ? Paper.highlight : .clear, height: 12, offset: -2)
            }
            .padding(.leading, stacked ? 0 : 4)
            .padding(.vertical, 12)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 99, alignment: .leading)
    }
}

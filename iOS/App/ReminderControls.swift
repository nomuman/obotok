import SwiftUI

struct ReminderControls: View {
    let record: CaptureRecord
    let showDeadlines: () -> Void
    let edit: () -> Void
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var busy = false

    private var stacked: Bool { typeSize >= .xxLarge }
    private var confirmed: Bool { store.scheduled.contains(record.id) }

    var body: some View {
        let proposal = record.notificationProposal
        VStack(alignment: .leading, spacing: 0) {
            if let alarm = record.reminder {
                scheduled(alarm)
            } else if let proposal {
                heading(record.preparationTitle == nil ? "通知案" : "準備の通知案", status: "未予約")
                time(proposal)
                Button("この日時に通知する", systemImage: "bell") {
                    busy = true
                    Task {
                        await store.setReminder(proposal, for: record.id)
                        busy = false
                    }
                }.buttonStyle(PaperButton())
            } else if !record.isCompleted {
                Button("日時を選んで通知", systemImage: "calendar.badge.clock", action: edit)
                    .buttonStyle(PaperButton(outlined: true))
            }
            secondaryActions(proposal: proposal)
            if let days = record.learnedLeadDays, let task = record.taskLabel {
                let lead = days == 0 ? "当日" : "\(days)日前"
                Button("「\(task)」の\(lead)の設定を忘れる") {
                    Task { await store.forgetRule(for: record.id) }
                }.frame(minHeight: 44).font(.seed(.subheadline))
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private func scheduled(_ alarm: Date) -> some View {
        let elapsed = alarm <= Date()
        let pending = store.schedulingIssue == nil ? "予約を確認中" : "予約未確認"
        let status = elapsed ? "通知時刻を経過" : (confirmed ? "予約済み" : pending)
        heading(record.automatic ? "自動通知" : (record.preparationTitle != nil ? "準備の通知" : "通知"), status: status)
        Button(action: edit) { time(alarm) }
            .buttonStyle(.plain).accessibilityHint("通知の日時を変更")
        if !elapsed && confirmed {
            Button("期限の一覧で確認", systemImage: "calendar", action: showDeadlines)
                .buttonStyle(PaperButton(outlined: true))
        } else if !elapsed, let issue = store.schedulingIssue {
            if case .unconfirmed = issue {
                Button("同じ日時でもう一度予約", systemImage: "arrow.clockwise") {
                    store.retryReminder(for: record.id)
                }.buttonStyle(PaperButton())
            } else if case .notAllowed = issue, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("通知がオフです。設定を開く", destination: url).frame(minHeight: 44)
            } else {
                Text(issue.message).font(.seed(.footnote)).foregroundStyle(Paper.soft)
            }
        }
        if elapsed {
            Button("日時を選び直す", systemImage: "calendar.badge.clock", action: edit)
                .buttonStyle(PaperButton(outlined: true))
        }
    }

    private func heading(_ title: String, status: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.seed(.body, weight: .bold))
            Spacer(minLength: 0)
            Text(status).font(.seed(.subheadline)).foregroundStyle(Paper.soft)
        }
    }

    private func time(_ date: Date) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(PrintDate.day(date)).font(.seed(29, relativeTo: .title, weight: .bold)).tracking(-1)
                Text("（\(PrintDate.weekday(date))）").font(.seed(.title3, weight: .bold))
            }
            Text(PrintDate.time(date)).font(.seed(36, relativeTo: .largeTitle, weight: .bold)).tracking(-1.3)
                .frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
        }
        .lineLimit(stacked ? nil : 1)
        .minimumScaleFactor(stacked ? 1 : 0.76)
        .padding(.top, 3).padding(.bottom, 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(PrintDate.dated(date, year: true))　\(PrintDate.time(date))")
    }

    private func secondaryActions(proposal: Date?) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if let alarm = record.reminder {
                Button(alarm <= .now ? "過ぎた通知を外す" : "通知を取り消す", role: .destructive) {
                    Task { await store.setReminder(nil, for: record.id) }
                }.foregroundStyle(Paper.danger).frame(minHeight: 44)
            } else if proposal != nil {
                Button("別の日時を選ぶ", action: edit).frame(minHeight: 44)
            }
            if !stacked { Spacer(minLength: 0) }
            let finish = record.reminder == nil ? "完了にする" : "完了して通知も止める"
            Button(record.isCompleted ? "未完了に戻す" : finish) {
                Task { await store.toggleCompleted(record.id) }
            }.frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .font(.seed(.subheadline, weight: .semibold)).padding(.top, 8)
    }
}

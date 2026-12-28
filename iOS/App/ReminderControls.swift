import SwiftUI
import UserNotifications

struct ReminderControls: View {
    let record: CaptureRecord
    let showDeadlines: () -> Void
    let edit: () -> Void
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var busy = false
    @State private var denied = false

    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        let proposal = record.notificationProposal
        VStack(alignment: .leading, spacing: 0) {
            if let alarm = record.reminder {
                scheduled(alarm)
            } else if let proposal {
                heading("通知の候補", at: proposal, status: .unbooked)
                time(proposal)
                if denied {
                    Text("通知を許可したら、この画面に戻って予約してください。")
                        .font(.seed(.footnote)).foregroundStyle(Paper.soft).padding(.bottom, 8)
                    notificationSettings
                } else {
                    Button {
                        busy = true
                        Task {
                            await store.setReminder(proposal, for: record.id)
                            if store.record(record.id)?.reminder == nil { await checkAccess() }
                            busy = false
                        }
                    } label: {
                        PaperLabel(title: "この日時で予約", icon: .pocketBell)
                    }.buttonStyle(PaperButton())
                }
            } else if !record.isCompleted {
                Button(action: edit) {
                    PaperLabel(title: "通知の日時を選ぶ", icon: .pocketBell)
                }.buttonStyle(PaperButton(outlined: true))
            }
            secondaryActions(proposal: proposal)
            if record.learnedLeadDays != nil, let task = record.taskLabel {
                Button("「\(task)」の通知を初期設定に戻す") {
                    Task { await store.forgetRule(for: record.id) }
                }.frame(minHeight: 44).font(.seed(.subheadline))
                Text("次回からの候補に反映されます。予約済みの日時は変わりません。")
                    .font(.seed(.footnote)).foregroundStyle(Paper.soft)
            }
        }
        .disabled(busy)
        .task(id: phase) {
            if phase == .active && proposal != nil { await checkAccess() }
        }
    }

    private func checkAccess() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if !Task.isCancelled { denied = settings.authorizationStatus == .denied }
    }

    @ViewBuilder private var notificationSettings: some View {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            Link("通知がオフです。設定を開く", destination: url)
                .buttonStyle(PaperButton(outlined: true))
        }
    }

    @ViewBuilder private func scheduled(_ alarm: Date) -> some View {
        let status = store.reminderStatus(for: record)
        heading(record.automatic ? "自動通知" : "通知", at: alarm, status: status)
        Button(action: edit) { time(alarm) }
            .buttonStyle(.plain).accessibilityHint("通知の日時を変更")
        if status == .scheduled {
            Button(action: showDeadlines) {
                PaperLabel(title: "期限の一覧で確認", icon: .pocketCalendar)
            }.buttonStyle(PaperButton(outlined: true))
        } else if status == .unconfirmed {
            Button("同じ日時でもう一度予約", systemImage: "arrow.clockwise") {
                store.retryReminder(for: record.id)
            }.buttonStyle(PaperButton())
        } else if status == .disabled {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("iPhoneの通知設定を開く", destination: url)
                    .buttonStyle(PaperButton(outlined: true))
            }
        } else if status == .limited, let issue = store.schedulingIssue {
            Text(issue.message).font(.seed(.footnote)).foregroundStyle(Paper.soft)
        } else if status == .elapsed {
            Button(action: edit) {
                PaperLabel(title: "日時を選び直す", icon: .pocketCalendar)
            }.buttonStyle(PaperButton(outlined: true))
        }
    }

    private func heading(_ title: String, at date: Date, status: ReminderStatus) -> some View {
        let timing = record.reminderTiming(date).map { typeSize.isAccessibilitySize ? "\n\($0)" : "（\($0)）" } ?? ""
        let heading = Text(title + timing).font(.seed(.body, weight: .bold))
        let state = Text(status.rawValue).font(.seed(.subheadline)).foregroundStyle(Paper.soft)
        return ViewThatFits(in: .horizontal) {
            if !stacked {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    heading.fixedSize()
                    Spacer(minLength: 10)
                    state.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 2) { heading; state }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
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
                Button(alarm <= .now ? "過ぎた通知を削除" : "通知を取り消す", role: .destructive) {
                    Task { await store.setReminder(nil, for: record.id) }
                }.foregroundStyle(Paper.danger).frame(minHeight: 44)
            } else if proposal != nil {
                Button("別の日時を選ぶ", action: edit).frame(minHeight: 44)
            }
            if !stacked { Spacer(minLength: 0) }
            CompletionButton(record: record).labelStyle(.titleOnly).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .font(.seed(.subheadline, weight: .semibold)).padding(.top, 8)
    }
}

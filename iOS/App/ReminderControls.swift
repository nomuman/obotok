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
                heading(record.preparationTitle == nil ? "通知の候補" : "準備を知らせる日時", status: ReminderStatus.unbooked.rawValue)
                time(proposal)
                if denied {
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
                        PaperLabel(title: "この日時に通知する", icon: .pocketBell)
                    }.buttonStyle(PaperButton())
                }
            } else if !record.isCompleted {
                Button(action: edit) {
                    PaperLabel(title: "日時を選んで通知", icon: .pocketBell)
                }.buttonStyle(PaperButton(outlined: true))
            }
            secondaryActions(proposal: proposal)
            if let days = record.learnedLeadDays, let task = record.taskLabel {
                let lead = days == 0 ? "当日" : "\(days)日前"
                Button("次の「\(task)」に\(lead)の設定を使わない") {
                    Task { await store.forgetRule(for: record.id) }
                }.frame(minHeight: 44).font(.seed(.subheadline))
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
        heading(record.automatic ? "自動通知" : (record.preparationTitle != nil ? "準備の通知" : "通知"),
                status: status.rawValue)
        Button(action: edit) { time(alarm) }
            .buttonStyle(.plain).accessibilityHint("通知の日時を変更")
        if status == .scheduled {
            Button(action: showDeadlines) {
                PaperLabel(title: "期限の一覧で確認", icon: .pocketCalendar)
            }.buttonStyle(PaperButton(outlined: true))
        } else if status == .unconfirmed, let issue = store.schedulingIssue {
            if case .unconfirmed = issue {
                Button("同じ日時でもう一度予約", systemImage: "arrow.clockwise") {
                    store.retryReminder(for: record.id)
                }.buttonStyle(PaperButton())
            } else if case .notAllowed = issue {
                notificationSettings
            } else {
                Text(issue.message).font(.seed(.footnote)).foregroundStyle(Paper.soft)
            }
        }
        if status == .elapsed {
            Button(action: edit) {
                PaperLabel(title: "日時を選び直す", icon: .pocketCalendar)
            }.buttonStyle(PaperButton(outlined: true))
        }
    }

    private func heading(_ title: String, status: String) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            Text(title).font(.seed(.body, weight: .bold))
            if !stacked { Spacer(minLength: 0) }
            Text(status).font(.seed(.subheadline)).foregroundStyle(Paper.soft)
        }
        .fixedSize(horizontal: false, vertical: true)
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

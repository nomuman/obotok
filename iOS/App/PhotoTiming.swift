import SwiftUI

extension ArchiveStore {
    func startTimer(_ page: CapturePage, step: PhotoHints.Step) {
        updateTools(page, notify: true) {
            guard $0.timer == nil else { return }
            $0.timer = RecipeTimer(seconds: step.seconds, step: step.source, next: step.next, now: .now)
            $0.preferred = .timer
        }
    }
}

private struct ToolAlarmStatus: View {
    @EnvironmentObject private var store: ArchiveStore
    let id: UUID

    var body: some View {
        if store.scheduled.contains(id) {
            Label(ReminderStatus.scheduled.summary, systemImage: "bell.fill")
                .font(.seed(.footnote)).foregroundStyle(Paper.soft)
        } else if let issue = store.schedulingIssue {
            if case .notAllowed = issue, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("通知がオフです。設定を開く", destination: url)
                    .font(.seed(.subheadline, weight: .bold)).frame(minHeight: 44)
            } else if case .limit = issue {
                ToolText(text: "通知は未予約です。" + issue.message)
            } else {
                ToolText(text: issue.message)
            }
        } else {
            ToolText(text: "通知の予約を確認中")
        }
    }
}

struct RecipeTimerView: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let steps: [PhotoHints.Step]
    @State private var index = 0
    @State private var editing = false

    private var step: PhotoHints.Step? { steps.indices.contains(index) ? steps[index] : steps.first }

    var body: some View {
        if let timer = page.tools?.timer {
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let remaining = timer.remaining(at: time.date)
                VStack(alignment: .leading, spacing: 12) {
                    if remaining > 0 {
                        Label(timer.end == nil ? "一時停止中" : timer.step, systemImage: "timer")
                            .font(.seed(.headline, weight: .bold))
                        HStack(spacing: 16) {
                            ZStack {
                                Circle().stroke(Paper.rule, lineWidth: 5)
                                Circle().trim(from: 0, to: CGFloat(remaining) / CGFloat(max(1, timer.seconds)))
                                    .stroke(Paper.sun, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }.frame(width: 36, height: 36)
                            Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
                                .font(.seed(46, relativeTo: .largeTitle, weight: .bold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.5)
                                .accessibilityLabel(RecipeTimer.duration(remaining))
                            Spacer()
                            Button {
                                store.updateTools(page, notify: timer.end == nil) { $0.timer?.toggle(at: .now) }
                            } label: {
                                Image(systemName: timer.end == nil ? "play.fill" : "pause.fill")
                                    .iconTarget().padding(5).foregroundStyle(Paper.print).background(Paper.sun, in: Circle())
                            }
                            .accessibilityLabel(timer.end == nil ? "再開" : "一時停止")
                        }
                        HStack {
                            if timer.end != nil { ToolAlarmStatus(id: timer.id) }
                            Spacer()
                            Button("タイマーを取り消す") { reset() }.frame(minHeight: 44)
                        }
                    } else {
                        Label("\(RecipeTimer.duration(timer.seconds))のタイマーが終了", systemImage: "checkmark.circle.fill")
                            .font(.seed(.headline, weight: .bold))
                    }
                    if let next = timer.next { nextStep(next, done: remaining == 0) }
                    if remaining == 0 {
                        Button("タイマーの設定に戻る", systemImage: "arrow.clockwise") { reset() }
                            .buttonStyle(PaperButton(outlined: true))
                    }
                }
            }
        } else {
            if let step {
                if steps.count > 1 {
                    Picker("手順", selection: $index) {
                        ForEach(steps.indices, id: \.self) { i in Text(steps[i].source).tag(i) }
                    }.pickerStyle(.menu)
                } else {
                    Text(step.source).font(.seed(.headline, weight: .bold))
                }
                Button { store.startTimer(page, step: step) } label: {
                    Label(step.label + "のタイマーを開始", systemImage: "timer")
                        .font(.seed(.body, weight: .bold)).foregroundStyle(Paper.print)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Paper.sun, in: RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(PressStyle())
                if let next = step.next { nextStep(next, done: false) }
            }
            Button(step == nil ? "タイマーの時間を決める" : "時間を変更", systemImage: "clock") {
                editing = true
            }.font(.seed(.subheadline, weight: .bold)).frame(minHeight: 44)
            .sheet(isPresented: $editing) {
                let value = step?.seconds ?? 300
                RecipeTimerEditor(page: page, step: step, minutes: value / 60, seconds: value % 60)
            }
        }
    }

    private func nextStep(_ next: String, done: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ToolText(text: done ? "次の手順" : "タイマーが終わったら")
            Text(next).font(.seed(done ? .title3 : .body, weight: done ? .bold : .regular))
        }
    }

    private func reset() {
        if let step = steps.firstIndex(where: { $0.source == page.tools?.timer?.next }) { index = step }
        store.updateTools(page) { $0.timer = nil }
    }
}

private struct RecipeTimerEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let step: PhotoHints.Step?
    @State var minutes: Int
    @State var seconds: Int

    var body: some View {
        ToolEditor(title: "タイマー", saveTitle: "開始", valid: minutes + seconds > 0) {
            store.startTimer(page, step: .init(seconds: minutes * 60 + seconds, source: step?.source ?? "タイマー",
                                                next: step?.next))
        } content: {
            if let step { Text(step.source) }
            HStack {
                Picker("分", selection: $minutes) {
                    ForEach(0...360, id: \.self) { Text("\($0)分") }
                }
                Picker("秒", selection: $seconds) {
                    ForEach(0..<60, id: \.self) { Text("\($0)秒") }
                }
            }.pickerStyle(.wheel)
        }
        .presentationDetents([.medium, .large])
    }
}

struct TimetableView: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let tables: [DepartureTable]
    @State private var selected = ""
    @State private var editing = false

    private var table: DepartureTable? {
        tables.count == 1 ? tables.first : tables.first { $0.title == selected }
    }

    var body: some View {
        if tables.count > 1 {
            Picker("使う時刻表", selection: $selected) {
                Text("曜日を選択").tag("")
                ForEach(tables) { Text($0.title).tag($0.title) }
            }.pickerStyle(.menu)
        }
        if let table {
            TimelineView(.everyMinute) { context in
                let next = table.next(at: context.date)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(table.title, systemImage: "bus")
                        Spacer()
                        Text("今 \(PrintDate.time(context.date))")
                    }.font(.seed(.subheadline, weight: .bold))
                    if let first = next.first {
                        ViewThatFits(in: .horizontal) {
                            HStack { departure(first); Spacer(); interval(first) }
                            VStack(alignment: .leading) { departure(first); interval(first) }
                        }
                        if next.count > 1 {
                            HStack {
                                Text("その次は \(next[1].time) 発")
                                Spacer()
                                ToolText(text: next[1].interval)
                            }.padding(12).background(Paper.sheet, in: RoundedRectangle(cornerRadius: 10))
                        }
                    } else {
                        Text("この時刻表では、今日の最終便の時刻を過ぎました。").font(.seed(.headline, weight: .bold))
                    }
                }
            }
            ToolText(text: table.text)
            ToolText(text: page.tools?.timetable == nil
                         ? "写真から読み取った時刻です。遅れや運休は反映されません。"
                         : "入力した時刻です。遅れや運休は反映されません。")
        } else if tables.isEmpty {
            ToolText(text: "写真を見ながら、使う便の時刻を入力できます。")
        }
        HStack {
            Button("時刻を編集", systemImage: "pencil") { editing = true }
                .frame(minHeight: 44)
            if page.tools?.timetable != nil {
                Spacer()
                Button("入力した時刻を消す") {
                    store.updateTools(page) { $0.timetable = nil }
                }.frame(minHeight: 44)
            }
        }.font(.seed(.subheadline))
        .sheet(isPresented: $editing) {
            TimetableEditor(page: page, input: table?.text ?? "")
        }
    }

    private func departure(_ next: DepartureTable.Departure) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(next.time).font(.seed(44, relativeTo: .largeTitle, weight: .bold)).marked(Paper.highlight)
            Text("発")
        }.fixedSize()
    }

    private func interval(_ next: DepartureTable.Departure) -> some View {
        Text(next.interval).font(.seed(.title3, weight: .bold)).fixedSize()
    }
}

private struct TimetableEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    @State var input: String

    var body: some View {
        let times = DepartureTable.times(in: input)
        ToolEditor(title: "発車時刻", saveTitle: "保存", valid: !times.isEmpty) {
            store.updateTools(page) { $0.timetable = times.map(DepartureTable.clock).joined(separator: " ") }
        } content: {
            Section("乗る曜日と行き先の発車時刻") {
                TextField("例　16:28 17:04 17:32", text: $input, axis: .vertical).lineLimit(3...10)
                Text("保存する時刻　" + times.map(DepartureTable.clock).joined(separator: "　"))
            }
        }
    }
}

struct ReplyCheckView: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let hints: PhotoHints
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let check = page.tools?.reply {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    VStack(alignment: .leading, spacing: 12) {
                        switch check.answer {
                        case .received:
                            heading("返事を確認済み")
                            Button("選び直す", systemImage: "arrow.uturn.backward") { answer(.waiting) }
                                .frame(minHeight: 44)
                        case .missing:
                            heading("返事はまだ届いていません")
                            if let contact = hints.contact {
                                Text(contact).textSelection(.enabled)
                            } else { ToolText(text: "写真に問い合わせ先がないか確認してください。") }
                            Button("返事が届いた") { answer(.received) }.buttonStyle(PaperButton())
                            Button("もう一度確認する日時を決める") { editing = true }.frame(minHeight: 44)
                        case .waiting:
                            if check.due > time.date {
                                heading("返事の確認")
                                Text("\(PrintDate.dated(check.due, year: true)) \(PrintDate.time(check.due))")
                                ToolAlarmStatus(id: check.id)
                                Button("もう届いた") { answer(.received) }.buttonStyle(PaperButton(outlined: true))
                            } else {
                                heading("返事は届いた？")
                                HStack {
                                    Button("まだ") { answer(.missing) }.buttonStyle(PaperButton(outlined: true))
                                    Button("届いた") { answer(.received) }.buttonStyle(PaperButton())
                                }
                            }
                        }
                    }
                }
                HStack {
                    if check.answer == .waiting { Button("日時を変更") { editing = true }.frame(minHeight: 44) }
                    Spacer()
                    Button("返事の確認をやめる") { store.updateTools(page) { $0.reply = nil } }.frame(minHeight: 44)
                }.font(.seed(.subheadline))
            } else {
                heading("返事が届いたか確認する")
                if let line = hints.reply { ToolText(text: line) }
                Button("確認する日時を選ぶ", systemImage: "bell") { editing = true }.buttonStyle(PaperButton())
            }
        }
        .sheet(isPresented: $editing) {
            ReplyDateEditor(page: page, line: hints.reply, due: suggestedDate)
        }
    }

    private var suggestedDate: Date {
        let now = Date()
        if let date = page.tools?.reply?.due, date > now { return date }
        return hints.checkDate(on: page, now: now)
    }

    private func answer(_ value: ReplyCheck.Answer) {
        let future = (page.tools?.reply?.due ?? .distantPast) > Date()
        store.updateTools(page, notify: value == .waiting && future) { $0.reply?.answer = value }
    }

    private func heading(_ title: String) -> some View {
        Label(title, systemImage: "envelope").font(.seed(.title3, weight: .bold))
    }
}

private struct ReplyDateEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let line: String?
    @State var due: Date

    var body: some View {
        ToolEditor(title: "返事の確認", saveTitle: "通知する", valid: due > .now) {
            store.updateTools(page, notify: true) {
                $0.reply = ReplyCheck(due: due)
                $0.preferred = .reply
            }
        } content: {
            if let line { Text(line) }
            Section {
                DatePicker("確認する日時", selection: $due, in: Date()...).datePickerStyle(.compact)
            } footer: {
                Text("通知をタップすると、この写真が開きます。Obotokがメールを読むことはありません。")
            }
        }.presentationDetents([.medium, .large])
    }
}

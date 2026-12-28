import SwiftUI

struct PagePlanView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let page: CapturePage
    let suggestion: PagePlan?
    @State private var editing = false

    private var plan: PagePlan? { page.tools?.pace ?? suggestion }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let plan {
                TimelineView(.everyMinute) { context in
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(plan.remaining == 0 ? "宿題おわり！" : "残り\(plan.remaining)ページ")
                                .font(.seed(.headline, weight: .bold))
                            Spacer()
                            ToolText(text: PrintDate.recorded(plan.deadline) + "まで")
                        }
                        if plan.remaining > 0 {
                            if let schedule = plan.schedule(from: context.date) {
                                controls(plan, schedule: schedule)
                            } else {
                                ToolText(text: "期限を過ぎました。続ける場合は新しい期限を選んでください。")
                            }
                        }
                    }
                }
            }
            Button(plan == nil ? "ページ数と期限を決める" : "ページ数や期限を変更", systemImage: "square.and.pencil") {
                editing = true
            }.buttonStyle(PaperButton(outlined: true))
        }
        .sheet(isPresented: $editing) {
            PagePlanEditor(page: page, rest: plan?.rest ?? 0, done: String(plan?.done ?? 0),
                           total: plan.map { String($0.total) } ?? "",
                           deadline: plan?.deadline ?? page.dates.last?.date ?? .now)
        }
    }

    @ViewBuilder private func controls(_ plan: PagePlan, schedule: PagePlan.Schedule) -> some View {
        Stepper(value: Binding(get: { schedule.rest }, set: { count in
            var next = plan
            next.rest = count
            store.updateTools(page) { $0.pace = next }
        }), in: 0...(schedule.days - 1)) {
            Text("休む日数　\(schedule.rest)日").font(.seed(.body, weight: .bold))
        }
        Rectangle().fill(Paper.rule).frame(height: 1)
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) :
            AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            Text("\(schedule.active)日で終える")
            if typeSize < .xxLarge { Spacer() }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(schedule.rate).font(.seed(.largeTitle, weight: .bold)).marked(Paper.highlight)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("ページ／日").font(.seed(.subheadline))
            }
        }
        ToolText(text: "今日から1日ごとに進めるページ数")
        ScrollView(.horizontal) {
            LazyHStack(spacing: 5) {
                ForEach(0..<schedule.days, id: \.self) { day in
                    let value = schedule.count(on: day)
                    Text(value.map(String.init) ?? "休")
                        .font(.seed(.footnote, weight: .bold))
                        .foregroundStyle(value == nil ? Paper.soft : Paper.print)
                        .padding(.horizontal, 5).frame(minWidth: 27, minHeight: 34)
                        .background(value == nil ? Paper.sheet : Paper.sun, in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("\(day + 1)日目、" + (value.map { "\($0)ページ" } ?? "休み"))
                }
            }
        }
    }
}

private struct PagePlanEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let rest: Int
    @State var done: String
    @State var total: String
    @State var deadline: Date

    var body: some View {
        let current = Int(ArchiveText.foldedLine(done)) ?? -1
        let target = Int(ArchiveText.foldedLine(total)) ?? 0
        let value = PagePlan(done: current, total: target, deadline: deadline, rest: rest)
        let schedule = value.schedule(from: .now)
        ToolEditor(title: "宿題のペース", saveTitle: "保存", valid: schedule != nil) {
            var updated = value
            updated.rest = schedule?.rest ?? 0
            store.updateTools(page) { $0.pace = updated }
        } content: {
            Section("ページ数") {
                LabeledContent("終わったページ数") {
                    TextField("0", text: $done).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                LabeledContent("全部のページ数") {
                    TextField("40", text: $total).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                DatePicker("期限", selection: $deadline, displayedComponents: .date)
            }
            if let schedule {
                Text("残り\(value.remaining)ページ・今日を含めて\(schedule.days)日")
            } else if total.isEmpty {
                Text("全部のページ数を入力すると、1日分の目安がわかります。")
            } else if !(1...99_999).contains(target) {
                Text("全部のページ数は1〜99,999の数字で入力してください。").foregroundStyle(Paper.danger)
            } else if !(0...target).contains(current) {
                Text("終わったページ数は0〜\(target)の数字で入力してください。").foregroundStyle(Paper.danger)
            } else {
                Text("期限は今日以降の日付にしてください。").foregroundStyle(Paper.danger)
            }
        }
    }
}

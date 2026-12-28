import SwiftUI

struct PhotoNoteView: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let event: String?
    let previous: CapturePage?
    @State private var editing = false
    @State private var source: CapturePage?
    @State private var removing = false

    var body: some View {
        if let previous, let note = previous.tools?.note {
            let lastYear = ArchiveText.calendar.component(.year, from: page.createdAt) ==
                ArchiveText.calendar.component(.year, from: previous.createdAt) + 1
            if page.tools?.hiddenNote == previous.id {
                Button("付箋を戻す", systemImage: "arrow.uturn.backward") {
                    store.updateTools(page) { $0.hiddenNote = nil }
                }.frame(minHeight: 44)
            } else {
                Button { source = previous } label: {
                    sticky(lastYear ? "去年の付箋" : "前回の付箋", date: previous.createdAt,
                           note: note, action: lastYear ? "去年の写真を見る" : "前回の写真を見る")
                }
                .buttonStyle(PressStyle())
                .fullScreenCover(item: $source) { original in
                    PictureInspector(title: "前回の写真", preview: store.cachedThumbnail(for: original)) {
                        await store.originalPhoto(for: original)
                    }.privacyCover()
                }
                Button("今回は隠す", systemImage: "eye.slash") {
                    store.updateTools(page) { $0.hiddenNote = previous.id }
                }
                .font(.seed(.subheadline)).foregroundStyle(Paper.soft).frame(minHeight: 44)
            }
        }
        if let note = page.tools?.note {
            Button { editing = true } label: {
                sticky("「\(note.topic)」の付箋", date: nil, note: note, action: "書き直す")
            }
            .buttonStyle(PressStyle())
            Button("付箋を削除") { removing = true }
                .font(.seed(.subheadline)).frame(minHeight: 44)
                .confirmationDialog("この付箋を削除しますか？", isPresented: $removing, titleVisibility: .visible) {
                    Button("付箋を削除", role: .destructive) { store.updateTools(page) { $0.note = nil } }
                }
        } else {
            Button(event.map { "次の\($0)に付箋を残す" } ?? "付箋を残す", systemImage: "square.and.pencil") {
                editing = true
            }.buttonStyle(PaperButton(outlined: true))
        }
        Color.clear.frame(height: 0)
            .sheet(isPresented: $editing) {
                PhotoNoteEditor(page: page, topic: page.tools?.note?.topic ?? event ?? previous?.tools?.note?.topic ?? "",
                                message: page.tools?.note?.message ?? "")
            }
    }

    private func sticky(_ heading: String, date: Date?, note: ReturnNote, action: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label(heading, systemImage: "note.text")
                Spacer(minLength: 6)
                if let date { Text(PrintDate.day(date, year: true)) }
            }.font(.seed(.footnote, weight: .bold))
            Text(verbatim: note.message).font(.seed(.title3, weight: .bold))
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Text(action)
                Image(systemName: "chevron.right")
            }.font(.seed(.subheadline))
        }
        .multilineTextAlignment(.leading).foregroundStyle(Paper.print)
        .padding(18).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
        .background(Paper.sun.opacity(0.58)).background(Paper.frame)
        .overlay(alignment: .bottomTrailing) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 20, y: 0))
                path.addLine(to: CGPoint(x: 0, y: 20))
                path.closeSubpath()
            }.fill(Paper.gold).frame(width: 20, height: 20)
                .background(Paper.page)
        }
        .shadow(color: .black.opacity(0.10), radius: 3, y: 3)
        .overlay(alignment: .top) {
            Rectangle().fill(Color(red: 0.92, green: 0.84, blue: 0.65).opacity(0.82))
                .frame(width: 88, height: 19).rotationEffect(.degrees(-3)).offset(y: -9)
        }
        .padding(.top, 9)
    }
}

private struct PhotoNoteEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    @State var topic: String
    @State var message: String

    var body: some View {
        let key = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        ToolEditor(title: "次回の付箋", saveTitle: "残す",
                   valid: (2...40).contains(ArchiveText.compact(key).count) && (1...160).contains(text.count)) {
            store.updateTools(page) { $0.note = ReturnNote(topic: key, message: text) }
        } content: {
            Section {
                TextField("例　運動会", text: $topic)
            } header: { Text("付箋を表示する言葉（2〜40文字）") } footer: {
                Text("次に同じ行事の写真を撮ると、写真の文字や呼び名をもとに付箋を表示します。")
            }
            Section("メモ") {
                TextField("例　ベビーカーなら東門が楽！", text: $message, axis: .vertical).lineLimit(3...8)
                Text("\(message.count) / 160").font(.seed(.caption)).foregroundStyle(Paper.soft)
            }
        }
    }
}

struct PackingView: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let page: CapturePage
    let suggestions: [PackingItem]
    @State private var words = false
    @State private var editing = false

    private var list: [PackingItem] { page.tools?.packing ?? suggestions }

    var body: some View {
        let count = list.filter(\.checked).count
        HStack {
            Text(count == list.count && count > 0 ? "ぜんぶそろった！" : "かばんに入れた？")
                .font(.seed(.title3, weight: .bold))
            Spacer()
            if !list.isEmpty { ToolText(text: "\(count) / \(list.count)") }
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9),
                                 count: typeSize.isAccessibilitySize || words ? 1 : 3), spacing: 10) {
            ForEach(list) { item in
                Button { toggle(item.id) } label: {
                    tile(item)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(words || item.name == item.label ? item.name : "\(item.label)、\(item.name)")
                .accessibilityValue(item.checked ? "用意できた" : "まだ")
                .accessibilityAddTraits(item.checked ? .isSelected : [])
            }
        }
        HStack {
            if !list.isEmpty {
                Button(words ? "絵で見る" : "おたよりの言葉で見る", systemImage: words ? "photo" : "textformat") {
                    words.toggle()
                }.frame(minHeight: 44)
            }
            Spacer()
            Button(list.isEmpty ? "持ち物を追加" : "編集", systemImage: "pencil") { editing = true }
                .frame(minHeight: 44)
        }.font(.seed(.subheadline, weight: .semibold))
        .sheet(isPresented: $editing) {
            PackingEditor(page: page, items: list)
        }
    }

    private func tile(_ item: PackingItem) -> some View {
        VStack(spacing: 8) {
            if !words {
                if let photo = store.page(item.photo) {
                    PageThumbnail(page: photo).frame(width: 66, height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                } else {
                    Text(picture(item.name)).font(.system(size: 44)).frame(height: 66)
                }
            }
            Text(words ? item.name : item.label).font(.seed(.subheadline, weight: .bold))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, words ? 32 : 2)
        }
        .frame(maxWidth: .infinity, minHeight: words ? 50 : 112)
        .padding(.vertical, 4)
        .background((item.checked ? Paper.sun : Paper.sheet).opacity(item.checked ? 0.24 : 1), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(item.checked ? Paper.ink : Paper.rule, lineWidth: item.checked ? 2 : 1) }
        .overlay(alignment: words ? .trailing : .topTrailing) {
            Image(systemName: item.checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22)).foregroundStyle(item.checked ? Paper.ink : Paper.soft)
                .background(Paper.page, in: Circle()).padding(5)
        }
        .contentShape(Rectangle())
    }

    private func picture(_ word: String) -> String {
        for (terms, symbol) in [(["体操", "上着", "服", "シャツ", "着替"], "👕"), (["歯", "はみがき"], "🪥"),
                                 (["水筒", "すいとう", "飲み物"], "🥤"), (["弁当", "おにぎり"], "🍱"),
                                 (["帽子", "ぼうし"], "🧢"), (["くつ", "靴", "上履"], "👟"),
                                 (["かばん", "リュック", "袋"], "🎒"), (["傘", "かさ"], "🌂"),
                                 (["タオル", "ハンカチ"], "🧺"), (["本", "ノート"], "📓")] {
            if ArchiveText.contains(word, terms) { return symbol }
        }
        return "📦"
    }

    private func toggle(_ id: UUID) {
        store.updateTools(page) { tools in
            var current = tools.packing ?? suggestions
            guard let i = current.firstIndex(where: { $0.id == id }) else { return }
            current[i].checked.toggle()
            tools.packing = current
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

private struct PackingEditor: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    @State var items: [PackingItem]
    @State private var choosing: PackingItem?

    var body: some View {
        ToolEditor(title: "持ち物", saveTitle: "保存", valid: items.allSatisfy {
            (1...48).contains(ArchiveText.compact($0.name).count) && $0.nickname.count <= 32
        }) {
            store.updateTools(page) { $0.packing = items }
        } content: {
            Section {
                ForEach($items) { $item in
                    HStack {
                        Button { choosing = item } label: {
                            if let photo = store.page(item.photo) {
                                PageThumbnail(page: photo).frame(width: 52, height: 52).clipped()
                            } else { Image(systemName: "photo.badge.plus").iconTarget(23) }
                        }.buttonStyle(.plain).accessibilityLabel("持ち物の写真を選ぶ")
                        VStack {
                            TextField("おたよりの言葉", text: $item.name)
                            TextField("呼び名（例　青い袋）", text: $item.nickname).font(.seed(.subheadline))
                        }
                        if item.photo != nil {
                            Button("写真を外す", systemImage: "xmark.circle") { item.photo = nil }
                                .buttonStyle(.plain).labelStyle(.iconOnly)
                        }
                    }
                }.onDelete { items.remove(atOffsets: $0) }
                Button("持ち物を追加", systemImage: "plus") { items.append(PackingItem(name: "")) }
                    .disabled(items.count >= 50)
            } footer: {
                Text("写真のボタンから、Obotokにある写真を選べます。次に同じ持ち物が出たときも、この写真と呼び名を使います。")
            }
        }
        .sheet(item: $choosing) { item in
            NavigationStack {
                PhotoChoices(excluding: page.id) { photo in
                    if let index = items.firstIndex(where: { $0.id == item.id }) { items[index].photo = photo.id }
                    choosing = nil
                }
                .navigationTitle("持ち物の写真").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("閉じる") { choosing = nil } }
            }.privacyCover()
        }
    }
}

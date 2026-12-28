import SwiftUI

struct ArchiveSearch: View {
    @Binding var category: ArchiveFilter?
    @Binding var shelf: Shelf
    let capture: () -> Void
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var typing: Bool

    var body: some View {
        let results = store.search(query, filter: category).filter(shelf.includes)
        VStack(spacing: 0) {
            searchLine
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize && !store.records.isEmpty { filters(count: results.count) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if typeSize.isAccessibilitySize && !store.records.isEmpty {
                            filters(count: results.count).padding(.horizontal, -22)
                        }
                        if !store.ready {
                            ProgressView("読み込み中").frame(maxWidth: .infinity)
                        } else if results.isEmpty {
                            empty.padding(.top, typing ? 16 : 0)
                        } else {
                            ForEach(results) { record in
                                SearchMatch(record: record, query: query)
                            }
                        }
                    }.padding(.horizontal, 22)
                }
                .defaultScrollAnchor(results.isEmpty && !typing && !typeSize.isAccessibilitySize ? .center : .top, for: .alignment)
                .scrollDismissesKeyboard(.interactively)
            }
            .sheetEdge()
            .animation(.easeOut(duration: 0.18), value: shelf)
            .animation(.easeOut(duration: 0.18), value: category)
        }
        .background(Paper.desk)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: store.ready, initial: true) { _, ready in
            typing = ready && !store.records.isEmpty
        }
    }

    private var searchLine: some View {
        HStack(spacing: 8) {
            PaperIcon(.pocketSearch, size: 29).iconMotion(.search, when: !query.isEmpty)
            TextField("写真の文字・型番・呼び名", text: $query, prompt: Text(""))
                .focused($typing).submitLabel(.search).textFieldStyle(.plain)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .font(.seed(typeSize.isAccessibilitySize ? 23 : 35, relativeTo: .title, weight: .bold))
                .tint(Paper.tag).onSubmit { typing = false }
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text(typeSize.isAccessibilitySize ? "検索" : "写真の文字・型番・呼び名")
                            .font(.seed(.callout)).foregroundStyle(Paper.onDesk)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.leading, 4).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("写真の文字・型番・呼び名で検索")
                .accessibilityIdentifier("searchQuery")
            if !query.isEmpty {
                Button(action: resetQuery) {
                    Image(systemName: "xmark.circle.fill").iconTarget(19).foregroundStyle(Paper.onDesk)
                }.accessibilityLabel("検索語を消す")
            }
            Button { dismiss() } label: {
                Text("閉じる").font(.seed(.callout, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(minWidth: 44, minHeight: 44).fixedSize().contentShape(Rectangle())
            }.accessibilityLabel("閉じる")
        }
        .foregroundStyle(Paper.chalk).buttonStyle(PressStyle())
        .frame(minHeight: 56).padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 17)
    }

    private func resetQuery() {
        query = ""
        typing = true
    }

    private var filtering: Bool { shelf != .all || category != nil }

    private func filters(count: Int) -> some View {
        let filters = [category?.label, shelf == .all ? nil : shelf.rawValue].compactMap { $0 }
        return HStack(spacing: 8) {
            Menu {
                ArchiveFilters(category: $category, shelf: $shelf)
            } label: {
                HStack(spacing: 8) {
                    Text(filtering ? filters.joined(separator: "・") : (typeSize.isAccessibilitySize ? "絞り込む" : "すべての種類"))
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 18, weight: .medium)).accessibilityHidden(true)
                }.font(.seed(.subheadline, weight: .semibold)).frame(minHeight: 44)
            }
            if filtering {
                Button { category = nil; shelf = .all } label: {
                    Image(systemName: "xmark.circle").iconTarget(18)
                }.accessibilityLabel("絞り込みを解除")
            }
            Spacer(minLength: 0)
            Text("\(count)件").font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                .accessibilityLabel("検索結果、\(count)件")
        }
        .buttonStyle(.plain).padding(.horizontal, 22).padding(.top, 10)
    }

    @ViewBuilder private var empty: some View {
        let short = typing && typeSize.isAccessibilitySize
        let miss = SearchMiss(records: store.records, filtered: filtering)
        switch miss {
        case .empty:
            ArchivePrompt(image: .firstPhoto, title: "まだ写真がありません",
                          message: "おたよりや家電のラベルを撮ると、写真に写った言葉や型番で探せます。",
                          button: "最初の1枚を撮る",
                          icon: PaperIcon(.pocketCamera, size: 26), compact: typing, action: capture)
        case .filtered:
            ArchivePrompt(image: .findPaper, title: short ? "該当なし" : "条件に合う写真がありません",
                          message: query.isEmpty ? "絞り込みを解除すると、すべての写真が表示されます。" : "入力した言葉はそのままで、すべての写真から探せます。",
                          button: "絞り込みを解除",
                          icon: Image(systemName: "line.3.horizontal.decrease.circle"),
                          compact: typing, shortButton: "絞り込み解除") {
                category = nil
                shelf = .all
            }
        case .reading:
            VStack(spacing: 8) {
                ProgressView("写真の文字を読み取り中")
                Text("読み取った文字が検索語と一致すると、ここに写真が表示されます。")
                    .font(.seed(.subheadline)).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity)
        case .unreadable, .noMatch:
            ArchivePrompt(image: .findPaper, title: short ? "見つかりません" : "見つかりませんでした",
                          message: miss == .unreadable
                            ? "文字を読み取れなかった写真があります。写真を開くと、もう一度読み取れます。"
                            : "「遠足」や「5028」など、言葉や型番の一部でも探せます。",
                          button: "検索語を消す", icon: Image(systemName: "xmark.circle"),
                          compact: typing, action: resetQuery)
        }
    }
}

private struct SearchMatch: View {
    let record: CaptureRecord
    let query: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: ArchiveStore
    @ScaledMetric(relativeTo: .callout) private var stripHeight = 52

    var body: some View {
        let match = record.matchingPage(for: query)
        let page = match?.page ?? record.pages.first
        let line = match?.line ?? page?.matchingLine(query)
        NavigationLink(value: ArchiveRoute.record(record.id, page: page?.id, query: query)) {
            HStack(spacing: 14) {
                if let page, line == nil, !typeSize.isAccessibilitySize {
                    PageThumbnail(page: page)
                        .frame(width: 58, height: 58)
                        .photoCorners(border: 2)
                }
                VStack(alignment: .leading, spacing: line == nil ? 4 : 10) {
                    HStack(spacing: 8) {
                        Text(record.title).font(.seed(.body, weight: .bold)).tracking(-0.35)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Paper.soft).accessibilityHidden(true)
                    }
                    if let page, let line {
                        PagePhoto(page: page, placement: .excerpt, line: line, query: query)
                            .frame(height: stripHeight)
                            .background(Paper.sheet)
                            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
                            .accessibilityElement(children: .ignore).accessibilityLabel(line)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if record.isPinned { PaperIcon(.pocketPin, size: 19, label: "ピン留め") }
                        if record.isCompleted { PaperIcon(.pocketCheck, size: 19, label: "完了") }
                        if let match, record.pages.count > 1 {
                            Ribbon().fill(Paper.gold).frame(width: 11, height: 16)
                            Text(record.pagePosition(match.page))
                        } else {
                            let category = line == nil && !typeSize.isAccessibilitySize ? store.category(for: record).label + "　" : ""
                            let count = record.pages.count > 1 ? "　全\(record.pages.count)枚" : ""
                            Text(category + PrintDate.recorded(record.createdAt) + count)
                        }
                    }
                    .font(.seed(14, relativeTo: .subheadline)).foregroundStyle(Paper.soft)
                }
            }
            .multilineTextAlignment(.leading).padding(.vertical, 14)
            .overlay(alignment: .bottom) { Rectangle().fill(Paper.rule).frame(height: 1) }
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .contextMenu { RecordActions(record: record) }
    }
}

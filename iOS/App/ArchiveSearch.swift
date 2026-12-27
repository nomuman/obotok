import SwiftUI

struct ArchiveSearch: View {
    @Binding var category: ArchiveFilter?
    @Binding var shelf: Shelf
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
                if !typeSize.isAccessibilitySize { filters(count: results.count) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if typeSize.isAccessibilitySize { filters(count: results.count).padding(.horizontal, -22) }
                        if !store.ready {
                            ProgressView("読み込み中").frame(maxWidth: .infinity)
                        } else if results.isEmpty {
                            empty
                        } else {
                            ForEach(results) { record in
                                SearchMatch(record: record, query: query)
                            }
                        }
                    }.padding(.horizontal, 22)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .sheetEdge()
        }
        .background(Paper.desk.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { typing = true }
    }

    private var searchLine: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 21, weight: .medium))
            TextField("写真の文字・型番・呼び名", text: $query, prompt: Text(""))
                .focused($typing).submitLabel(.search).textFieldStyle(.plain)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .font(.seed(typeSize.isAccessibilitySize ? 23 : 35, relativeTo: .title, weight: .bold))
                .tint(Paper.sun).onSubmit { typing = false }
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text(typeSize.isAccessibilitySize ? "検索" : "写真の文字・型番・呼び名")
                            .font(.seed(.callout)).foregroundStyle(Paper.onDesk)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.leading, 4).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("searchQuery")
            Button { dismiss() } label: {
                if typeSize.isAccessibilitySize {
                    Image(systemName: "xmark").iconTarget()
                } else {
                    Text("閉じる").font(.seed(.callout, weight: .semibold))
                        .frame(minWidth: 44, minHeight: 44).fixedSize()
                }
            }.accessibilityLabel("閉じる")
        }
        .foregroundStyle(Paper.chalk).buttonStyle(.plain)
        .frame(minHeight: 56).padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 17)
    }

    private var filtering: Bool { shelf != .all || category != nil }

    private func filters(count: Int) -> some View {
        let filters = [category?.label, shelf == .all ? nil : shelf.rawValue].compactMap { $0 }
        return HStack(spacing: 8) {
            Menu {
                ArchiveFilters(category: $category, shelf: $shelf)
            } label: {
                HStack(spacing: 8) {
                    Text(filtering ? filters.joined(separator: "・") : "すべての種類")
                    Image(systemName: "slider.horizontal.3")
                }.font(.seed(.subheadline, weight: .semibold)).frame(minHeight: 44)
            }
            if filtering {
                Button { category = nil; shelf = .all } label: {
                    Image(systemName: "xmark.circle").iconTarget(18)
                }.accessibilityLabel("絞り込みを解除")
            }
            Spacer(minLength: 0)
            Text("\(count)件").font(.seed(.subheadline)).foregroundStyle(Paper.soft)
        }
        .buttonStyle(.plain).padding(.horizontal, 22).padding(.top, 10)
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Text(store.records.isEmpty ? "まだ写真がありません" : "見つかりませんでした").font(.seed(.headline))
            if filtering {
                Button("すべての写真から探す") { category = nil; shelf = .all }
                    .frame(minHeight: 44)
            } else if !query.isEmpty {
                Button("検索をやり直す") { query = ""; typing = true }
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 32)
    }
}

private struct SearchMatch: View {
    let record: CaptureRecord
    let query: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var stripHeight = 52

    var body: some View {
        let match = record.matchingPage(for: query)
        let page = match?.page ?? record.pages.first
        let line = match?.line ?? page?.matchingLine(query)
        NavigationLink(value: ArchiveRoute.record(record.id, page: page?.id, query: query)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text(record.title).font(.seed(.body, weight: .bold)).tracking(-0.35)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .medium))
                }
                if let page {
                    PagePhoto(page: page, placement: .excerpt, line: line, query: query)
                        .frame(height: stripHeight)
                        .background(Paper.sheet)
                        .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
                        .accessibilityElement(children: .ignore).accessibilityLabel(line ?? "")
                    HStack(spacing: 7) {
                        if record.isPinned { Image(systemName: "pin.fill").accessibilityLabel("ピン留め") }
                        if record.isCompleted { Image(systemName: "checkmark.circle.fill").accessibilityLabel("完了") }
                        if record.pages.count > 1, match != nil {
                            Ribbon().fill(Paper.gold).frame(width: 11, height: 16)
                            Text(record.pagePosition(page))
                        } else {
                            Text("\(PrintDate.recorded(record.createdAt))に記録")
                            if record.pages.count > 1 { Text("全\(record.pages.count)枚") }
                        }
                    }
                    .font(.seed(14, relativeTo: .subheadline)).foregroundStyle(Paper.soft)
                }
            }
            .multilineTextAlignment(.leading).padding(.top, 12).padding(.bottom, 16)
            .overlay(alignment: .bottom) { Paper.rule.frame(height: 1) }
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }
}

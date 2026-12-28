import SwiftUI

extension PhotoTool {
    var icon: String {
        switch self {
        case .note: return "note.text"
        case .timer: return "timer"
        case .packing: return "backpack"
        case .timetable: return "bus"
        case .route: return "arrow.uturn.backward"
        case .reference: return "doc.on.doc"
        case .seat: return "ticket"
        case .reply: return "envelope.badge"
        case .pace: return "book"
        }
    }
}

struct PhotoAnalysis: Sendable {
    struct Input: Equatable {
        let pageID: UUID
        let text: String
        let alias: String
        let timetable: String?
        let pending: Bool

        init(_ page: CapturePage, _ record: CaptureRecord) {
            pageID = page.id
            text = page.text
            alias = record.alias
            timetable = page.tools?.timetable
            pending = page.pending
        }
    }

    let hints: PhotoHints
    let previous: CapturePage?
    let items: [PackingItem]

    static func read(_ page: CapturePage, alias: String, records: [CaptureRecord]) async -> Self {
        let hints = PhotoHints(page: page, alias: alias)
        let pages = records.flatMap(\.pages).filter { $0.createdAt < page.createdAt }
        let previous = pages.filter {
            $0.tools?.note?.matches($0, to: page, title: alias) == true
        }.max { $0.createdAt < $1.createdAt }
        let items = hints.items.isEmpty ? [] : PackingItem.suggested(hints.items, from: pages)
        return Self(hints: hints, previous: previous, items: items)
    }

    func choices(_ page: CapturePage, in record: CaptureRecord, event: UUID? = nil) -> [PhotoTool] {
        guard hints.pageID == page.id else { return [] }
        let first = record.pages.first?.tools
        let choices = hints.choices(for: page, previous: previous != nil,
                                    hasRoute: first?.route != nil || first?.preferred == .route)
        if let event {
            if event == page.tools?.timer?.id { return [.timer] + choices.filter { $0 != .timer } }
            if event == page.tools?.reply?.id { return [.reply] + choices.filter { $0 != .reply } }
        }
        return page.tools?.hidden == true ? [] : choices
    }
}

struct PhotoToolPicker: View {
    @EnvironmentObject private var store: ArchiveStore
    @Environment(\.dismiss) private var dismiss
    let page: CapturePage
    let choices: [PhotoTool]

    var body: some View {
        NavigationStack {
            List {
                if !choices.isEmpty {
                    Section("この写真に合う操作") { rows(choices) }
                }
                Section { rows(PhotoTool.allCases.filter { !choices.contains($0) }) }
                Section {
                    Button("表示する操作を自動で選ぶ", systemImage: "wand.and.stars") { select(nil) }
                    Button("この写真では候補を隠す", systemImage: "eye.slash") { select(nil, hidden: true) }
                }
            }
            .navigationTitle("写真からできること")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("閉じる") { dismiss() } }
        }
        .tint(Paper.ink)
        .privacyCover()
    }

    private func rows(_ tools: [PhotoTool]) -> some View {
        ForEach(tools) { tool in
            Button { select(tool) } label: {
                HStack {
                    Label(tool.title, systemImage: tool.icon)
                    Spacer()
                    if tool == page.tools?.preferred { Image(systemName: "checkmark") }
                }
                .frame(minHeight: 36)
            }
        }
    }

    private func select(_ tool: PhotoTool?, hidden: Bool = false) {
        store.updateTools(page) { $0.preferred = tool; $0.hidden = hidden }
        dismiss()
    }
}

struct PhotoActionPanel: View {
    let record: CaptureRecord
    let page: CapturePage
    let analysis: PhotoAnalysis
    let choices: [PhotoTool]
    @Binding var link: PhotoTool?
    let select: (CapturePage) -> Void
    let addPage: () -> Void
    let showMore: () -> Void

    var body: some View {
        if let tool = choices.first {
            VStack(alignment: .leading, spacing: 12) {
                switch tool {
                case .note:
                    PhotoNoteView(page: page, event: analysis.hints.event, previous: analysis.previous)
                case .timer:
                    RecipeTimerView(page: page, steps: analysis.hints.steps)
                case .packing:
                    PackingView(page: page, suggestions: analysis.items)
                case .timetable:
                    TimetableView(page: page, tables: analysis.hints.departures)
                case .route:
                    ReturnRouteView(record: record, page: page, select: select, add: addPage)
                case .reference, .seat:
                    PhotoLinkView(page: page, tool: tool, hints: analysis.hints) { link = tool }
                case .reply:
                    ReplyCheckView(page: page, hints: analysis.hints)
                case .pace:
                    PagePlanView(page: page, suggestion: analysis.hints.plan)
                }
                if choices.count > 1 {
                    Button { showMore() } label: {
                        HStack {
                            Image(systemName: choices[1].icon)
                            Text(choices[1].title)
                            if choices.count > 2 { Text("ほか\(choices.count - 2)件") }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.seed(.subheadline)).foregroundStyle(Paper.soft)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
            .id(tool)
            .frame(maxWidth: .infinity, alignment: .leading)
            .privacySensitive()
            .sheet(item: $link) { action in
                PhotoLinkEditor(page: page, tool: action, hints: analysis.hints, add: addPage)
                    .privacyCover()
            }
            Rectangle().fill(Paper.rule).frame(height: 1).padding(.vertical, 18)
        }
    }
}

struct PhotoActionBadge: View {
    @EnvironmentObject private var store: ArchiveStore
    let page: CapturePage
    let hints: PhotoHints
    let tool: PhotoTool
    let imageSize: CGSize
    @Binding var link: PhotoTool?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !typeSize.isAccessibilitySize {
            if tool == .timer, page.tools?.timer == nil, hints.steps.count == 1, let step = hints.steps.first {
                badge(step.label, line: step.source, query: String(step.seconds >= 60 ? step.seconds / 60 : step.seconds),
                      icon: "play.fill") {
                    store.startTimer(page, step: step)
                }
            } else if tool == .reference, let line = hints.reference {
                badge("別紙参照", line: line, query: "別紙", icon: "map") { link = .reference }
            } else if tool == .seat, let seat = hints.seat {
                badge(page.tools?.seat?.code ?? seat.label, line: seat.source, query: seat.number, icon: "mappin") {
                    link = .seat
                }
            }
        }
    }

    @ViewBuilder private func badge(_ title: String, line: String, query: String, icon: String,
                                   action: @escaping () -> Void) -> some View {
        if let mark = page.location(of: line, query: query)?.mark, imageSize.width > 0, imageSize.height > 0 {
            GeometryReader { geometry in
                let size = geometry.size
                let scale = min(size.width / imageSize.width, size.height / imageSize.height)
                let x = size.width * 0.5 + (mark.midX - 0.5) * imageSize.width * scale
                let y = size.height * 0.5 + (mark.midY - 0.5) * imageSize.height * scale
                Button(action: action) {
                    Label(title, systemImage: icon)
                        .font(.seed(.subheadline, weight: .bold)).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(Paper.print).background(Paper.sun, in: Capsule())
                        .overlay { Capsule().stroke(Paper.frame, lineWidth: 2) }
                        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(tool == .timer ? "\(title)のタイマーを開始" : title)
                .position(x: min(max(74, x), size.width - 74), y: min(max(22, y), size.height - 22))
            }
        }
    }
}

struct ToolEditor<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let saveTitle: String
    let valid: Bool
    let save: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            Form { content() }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saveTitle) { save(); dismiss() }.disabled(!valid)
                    }
                }
        }
        .tint(Paper.ink)
        .privacyCover()
    }
}

struct ToolText: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.seed(.subheadline)).foregroundStyle(Paper.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}

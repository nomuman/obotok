import SwiftUI

private actor LegacyRegions {
    static let shared = LegacyRegions()
    private var cache = [UUID: PageReading]()
    private var reading: Task<Void, Never>?

    func locate(page: CapturePage, line: String, query: String, url: URL) async -> LocatedLine? {
        while let reading, cache[page.id] == nil {
            await reading.value
            if Task.isCancelled { return nil }
        }
        if cache[page.id] == nil {
            let task = Task {
                defer { reading = nil }
                let result = try? await PageReader.read(page, at: url)
                if cache.count >= 10 { cache.removeAll(keepingCapacity: true) }
                cache[page.id] = result
            }
            reading = task
            await task.value
        }
        guard let result = cache[page.id], let regions = result.regions else { return nil }
        return .find(line, query: query, text: result.text, regions: regions)
    }
}

struct PhotoProgress: View {
    @State private var visible = false

    var body: some View {
        ProgressView()
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.12)) { visible = true } }
            }
    }
}

struct PagePhoto: View {
    enum Placement { case full, feature, excerpt }
    let page: CapturePage
    let placement: Placement
    var line: String?
    var query = ""
    var onLoad: ((UIImage) -> Void)?
    @EnvironmentObject private var store: ArchiveStore
    @State private var photo: (id: UUID, image: UIImage)?
    @State private var legacy: LocatedLine?
    @State private var failed = false

    private var pixels: Int { placement == .feature ? 640 : 1280 }

    private struct Request: Equatable {
        let page: UUID
        let line: String?
        let query: String
    }

    var body: some View {
        let location = page.regions == nil ? legacy : line.flatMap { page.location(of: $0, query: query) }
        Group {
            if let photo = (photo?.id == page.id ? photo?.image : nil) ?? store.cachedThumbnail(for: page, pixels: pixels) {
                switch placement {
                case .full:
                    Image(uiImage: photo).resizable().scaledToFit()
                        .overlay { if let location { overlay(location.mark) } }
                        .compositingGroup()
                case .feature:
                    GeometryReader { bounds in
                        let ratio = max(bounds.size.width / photo.size.width, bounds.size.height / photo.size.height)
                        Image(uiImage: photo).resizable()
                            .frame(width: photo.size.width * ratio, height: photo.size.height * ratio)
                            .overlay { if let location { overlay(location.mark) } }
                            .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
                    }.clipped()
                case .excerpt:
                    if let location {
                        excerpt(photo, location)
                    } else {
                        fallback(photo)
                    }
                }
            } else if failed {
                Label("写真を開けません", systemImage: "photo").font(.seed(.footnote))
            } else {
                PhotoProgress().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.easeOut(duration: 0.16), value: photo?.id)
        .privacySensitive()
        .task(id: page.id) {
            guard photo?.id != page.id else { return }
            failed = false
            let result = await store.thumbnail(for: page, pixels: pixels)
            guard !Task.isCancelled else { return }
            photo = result.map { (page.id, $0) }
            if let result { onLoad?(result) }
            failed = result == nil
        }
        .task(id: Request(page: page.id, line: line, query: query)) {
            legacy = nil
            guard placement != .feature, let line, page.regions == nil, !page.pending, !page.failed else { return }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            let found = await LegacyRegions.shared.locate(page: page, line: line, query: query,
                                                          url: ArchiveStore.fileURL(for: page))
            if !Task.isCancelled { legacy = found }
        }
    }

    private func overlay(_ box: CGRect) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            Rectangle()
                .fill(Paper.sun.opacity(0.88))
                .frame(width: width * box.width + 5, height: height * box.height * 1.18 + 2)
                .rotationEffect(.degrees(-0.9))
                .position(x: width * box.midX, y: height * box.midY)
        }
        .clipped().blendMode(.multiply).allowsHitTesting(false)
    }

    private func excerpt(_ photo: UIImage, _ location: LocatedLine) -> some View {
        GeometryReader { area in
            let size = area.size
            let image = photo.size
            let row = location.row
            let targetHeight = size.height * 0.44 / (row.height * image.height)
            let fitWidth = size.width * 0.89 / (row.width * image.width)
            let scale = max(size.width / image.width, size.height / image.height, min(targetHeight, fitWidth, 4))
            let width = image.width * scale
            let height = image.height * scale
            let x = min(0, max(size.width - width, size.width * 0.5 - row.midX * width))
            let y = min(0, max(size.height - height, size.height * 0.5 - row.midY * height))
            Image(uiImage: photo).resizable()
                .frame(width: width, height: height)
                .overlay { overlay(location.mark) }
                .compositingGroup()
                .offset(x: x, y: y)
        }
        .clipped()
    }

    private func fallback(_ image: UIImage) -> some View {
        HStack(spacing: 12) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 52, height: 52).clipped()
            if let line {
                Text(line).font(.seed(.callout)).lineLimit(2)
            } else {
                Text(page.tags.first ?? store.record(page.recordID).map { store.category(for: $0).label } ?? "写真")
                    .font(.seed(.subheadline)).foregroundStyle(Paper.soft)
            }
            Spacer(minLength: 0)
        }
    }
}

import CloudKit
import PhotosUI
import VisionKit
import SwiftUI
import UserNotifications

extension Color {
    static let supportingText = Color(uiColor: .label).opacity(0.68)
}

extension Font {
    static func seed(_ style: TextStyle, weight: Weight = .regular) -> Font {
        let size: CGFloat
        switch style {
        case .largeTitle: size = 34
        case .title: size = 28
        case .title2: size = 22
        case .title3: size = 20
        case .headline, .body: size = 17
        case .callout: size = 16
        case .subheadline: size = 15
        case .footnote: size = 13
        case .caption: size = 12
        default: size = 11
        }
        return .seed(size, relativeTo: style, weight: weight)
    }
}

@main
struct ObotokApp: App {
    @AppStorage(AppTheme.key) private var theme = AppTheme.classic
    @UIApplicationDelegateAdaptor(FamilyAppDelegate.self) private var delegate
    @StateObject private var sound = AppSound()
    @StateObject private var store = ArchiveStore()
    @StateObject private var plus = PlusStore()

    init() {
        #if DEBUG && targetEnvironment(simulator)
        // Exercise a cold shortcut launch without triggering an external URL prompt.
        if let destination = ProcessInfo.processInfo.environment["OBOTOK_TEST_ENTRY"] {
            ObotokEntry.request(destination)
        }
        #endif
        let bar = UINavigationBarAppearance()
        bar.configureWithDefaultBackground()
        if let face = UIFont(name: "LINESeedJPApp_TTF-Regular", size: 17) {
            bar.titleTextAttributes = [.font: face]
            bar.largeTitleTextAttributes = [.font: face.withSize(31)]
        }
        UINavigationBar.appearance().standardAppearance = bar
        UNUserNotificationCenter.current().delegate = ReminderOpener.shared
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(sound)
                .environmentObject(store)
                .environmentObject(plus)
                #if !OBOTOK_PURCHASE_TESTS
                .task { await plus.observe() }
                .task { await HouseStore.shared.observe() }
                #endif
                .font(.seed(.body))
                .tint(Paper.tint)
                .environment(\.appTheme, theme)
                .environment(\.locale, Locale(identifier: "ja_JP"))
        }
    }
}

private final class ReminderOpener: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderOpener()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        let info = response.notification.request.content.userInfo
        let id = (info["id"] as? String).flatMap(UUID.init(uuidString:))
        let page = (info["page"] as? String).flatMap(UUID.init(uuidString:))
        let event = response.notification.request.identifier.split(separator: ".").last
            .flatMap { UUID(uuidString: String($0)) }
        Task { @MainActor in
            let query = page.map { "?page=" + $0.uuidString + "&event=" + (event?.uuidString ?? "") } ?? ""
            ObotokEntry.request(id.map { "record/" + $0.uuidString + query } ?? "due")
            completionHandler()
        }
    }
}

enum Destination: Equatable {
    case capture, archive, search, due, detail(UUID, page: UUID? = nil, event: UUID? = nil)
}

private enum CameraOrigin: Equatable {
    case archive, record(UUID)
}

private enum HomeSheet: String, Identifiable {
    case family, preferences
    var id: String { rawValue }
}

struct HomeView: View {
    @EnvironmentObject private var sound: AppSound
    @EnvironmentObject private var store: ArchiveStore
    @AppStorage("welcomeComplete") private var welcomeComplete = false
    @AppStorage("deferredCamera") private var deferredCamera = false
    @EnvironmentObject private var plus: PlusStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var screen: Destination?
    @State private var archiveID = UUID()
    @ObservedObject private var albums = AlbumStore.shared
    @State private var cameraOrigin: CameraOrigin?
    private var cameraVisible: Bool { screen == .capture || cameraOrigin != nil }
    @State private var sheet: HomeSheet?
    @State private var deferredEntry: URL?
    @State private var picker = false
    @State private var scanning = false
    @State private var imports = [PhotosPickerItem]()
    @State private var adding: UUID?
    @State private var shotTarget: UUID?
    @State private var shotID = UUID()
    @State private var shooting = false
    @State private var recentPageID: UUID?
    @State private var familyPickerOpen = false
    @State private var outgoing: FamilySelection?
    @State private var last: UUID?
    @State private var toast = UUID()
    @State private var importTarget: UUID?
    @State private var importTask: Task<Void, Never>?
    @State private var importProgress = ""
    private var importing: Bool { importTask != nil }
    @State private var activeInbox = false
    @State private var error: String?
    @State private var loadFailed = false

    private var mainContent: some View {
        ZStack {
            if store.ready && !welcomeComplete && screen == nil {
                Welcome { destination in
                    deferredCamera = destination == .archive
                    welcomeComplete = true
                    show(destination)
                }
            } else if let screen, store.ready || screen == .capture {
                if screen != .capture {
                    ArchiveView(path: screen.archivePath(in: store), cameraPresented: cameraVisible,
                                addPage: openCamera, sharePhoto: sharePhoto, capture: { openCamera() },
                                importPhotos: choosePhotos, family: { present(.family) }) {
                        actions
                    }
                    .id(archiveID)
                    .opacity(cameraVisible ? 0 : 1)
                    .disabled(importing || cameraVisible)
                    .allowsHitTesting(!cameraVisible)
                    .accessibilityHidden(cameraVisible)
                }
                ZStack {
                    if cameraVisible {
                        camera
                            .accessibilityElement(children: .contain)
                            .accessibilityAddTraits(.isModal)
                            .swipeBack(enabled: cameraOrigin != nil && !shooting && !albums.sending && cameraAvailable, action: closeCamera)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                    }
                }
                .allowsHitTesting(cameraVisible)
                .accessibilityHidden(!cameraVisible)
                .zIndex(1)
            } else if loadFailed {
                ContentUnavailableView {
                    Label("記録を開けません", systemImage: "doc")
                } actions: {
                    Button("再読み込み") { loadFailed = false }
                }.foregroundStyle(Paper.chalk).tint(Paper.tag)
            } else {
                ProgressView("読み込み中").tint(Paper.chalk).foregroundStyle(Paper.chalk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Paper.desk)
        .animation(.easeInOut(duration: 0.2), value: archiveID)
        .animation(.smooth(duration: reduceMotion ? 0.16 : 0.26), value: cameraVisible)
        .animation(.easeOut(duration: 0.18), value: screen == nil)
    }

    private var layeredContent: some View {
        ZStack {
            mainContent
            if importing {
                VStack(spacing: 16) {
                    ProgressView(importProgress).tint(.white)
                    Button("取り込みを止める") { importTask?.cancel() }
                        .buttonStyle(.bordered)
                }
                .padding(22)
                .foregroundStyle(.white)
                .tint(.white)
                .background(.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 18))
            }
            if scene != .active {
                Rectangle().fill(Paper.desk).ignoresSafeArea().accessibilityHidden(true)
            }
        }
    }

    private var observedContent: some View {
        layeredContent
        .sensoryFeedback(.error, trigger: error != nil) { _, showing in showing }
        .modifier(SoundScene(browsing: allowsMusic))
        .onReceive(store.confirmations) { confirmation in
            switch confirmation {
            case .pinned: sound.play(.pinned)
            case .completed: sound.play(.completed)
            case .restored: sound.play(.saved)
            }
        }
        .onChange(of: scene) { _, phase in
            if phase == .background {
                store.discardThumbnails()
                loadFailed = false
            }
            #if !OBOTOK_PURCHASE_TESTS
            if phase == .active {
                Task { await plus.refresh() }
                Task { await HouseStore.shared.refresh() }
            }
            #endif
        }
        .onOpenURL(perform: route)
        .onChange(of: shooting || familyPickerOpen || picker || scanning || importing) { _, busy in
            guard !busy, let url = deferredEntry else { return }
            deferredEntry = nil
            route(url)
        }
        .onChange(of: store.savedRecords) { _, _ in updateWidget() }
        .onReceive(NotificationCenter.default.publisher(for: .obotokRoute)) { _ in consumeIntent() }
        .onChange(of: albums.presentFamily, initial: true) { _, requested in
            if requested { albums.presentFamily = false; ObotokEntry.request("family") }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged).receive(on: RunLoop.main)) { _ in
            albums.resetAccount()
            if albums.enabled { Task { await albums.refresh() } }
        }
        .task(id: scene == .active && cameraVisible) {
            if scene == .active && cameraVisible && albums.enabled { await albums.refresh() }
        }
    }

    private var presentedContent: some View {
        observedContent
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .family:
                    NavigationStack {
                        AlbumsView(importPhoto: { data in
                            let id = try await store.capture(data)
                            sound.play(.saved)
                            return id
                        }, open: show)
                    }.id(albums.version)
                case .preferences: SettingsView()
                }
            }
            .foregroundStyle(.primary)
            .font(.seed(.body))
            .tint(Paper.tint)
            .privacyCover()
        }
        .fullScreenCover(item: $outgoing, onDismiss: {
            familyPickerOpen = false
            toast = UUID()
        }) { selection in
            FamilyView(selection: selection)
                .id(selection.id)
                .font(.seed(.body)).tint(Paper.ink).privacyCover()
        }
        .fullScreenCover(isPresented: $scanning) {
            PaperScanner(store: store, destination: adding) { id in
                scanning = false
                if let id {
                    if !cameraVisible { show(.archive); return }
                    adding = nil
                    recentPageID = store.record(id)?.pages.last?.id
                    last = id
                    toast = UUID()
                }
            }
            .interactiveDismissDisabled()
            .privacyCover()
        }
        .photosPicker(isPresented: $picker, selection: $imports, maxSelectionCount: 10,
                      selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
    }

    var body: some View {
        presentedContent
        .onChange(of: imports) { _, batch in
            guard !batch.isEmpty else { return }
            imports = []
            let target = importTarget
            importTarget = nil
            importProgress = "写真を取り込み中"
            importTask = Task { await ingest(batch, target: target) }
        }
        .onChange(of: store.errorMessage) { _, message in
            if let message, sheet == nil { error = message; store.errorMessage = nil }
        }
        .noticeAlert($error)
        .onChange(of: albums.sending) { _, sending in
            if !sending { toast = UUID() }
        }
        .task(id: toast) {
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled && !familyPickerOpen && !albums.sending { last = nil }
        }
        .task(id: scene == .active && !loadFailed) {
            guard scene == .active, !loadFailed else { return }
            consumeIntent()
            await store.start()
            guard !Task.isCancelled else { return }
            guard store.ready else {
                loadFailed = screen != .capture
                return
            }
            #if DEBUG && targetEnvironment(simulator)
            if let value = ProcessInfo.processInfo.environment["OBOTOK_TEST_REMINDER_ID"],
               let id = UUID(uuidString: value), let record = store.record(id), record.reminder == nil {
                store.setAlias("通知から開くテスト", for: id)
                await store.setReminder(Date.now.addingTimeInterval(75), for: id)
            }
            #endif
            if screen == nil && !store.records.isEmpty { screen = .archive }
            updateWidget()
            await drainInbox()
            guard !Task.isCancelled else { return }
            if !store.records.isEmpty || screen != nil { welcomeComplete = true }
            if screen == nil && welcomeComplete {
                screen = store.records.isEmpty && !deferredCamera ? .capture : .archive
            }
            await LockedIntake.observe(store: { data, id, date in
                _ = try await store.capture(data, sourceID: id, capturedAt: date)
            }, onFailure: { error = $0 })
        }
    }

    private var allowsMusic: Bool {
        !picker && !scanning && (sheet == .preferences || (store.ready && screen != nil && !cameraVisible))
    }

    private var cameraAvailable: Bool {
        scene == .active && sheet == nil && !familyPickerOpen && !picker && !scanning && !importing && error == nil
    }

    private var camera: some View {
        ZStack {
            NativeCamera(enabled: cameraAvailable,
                         willCapture: {
                             shooting = true
                             shotID = UUID()
                             shotTarget = adding
                             last = nil
                         }, didFinish: { shooting = false },
                         photoImport: (importTitle, choosePhotos),
                         accessory: cameraAccessory
                            .animation(.easeInOut(duration: 0.18), value: adding)
                            .animation(.easeInOut(duration: 0.18), value: last)
                            .disabled(importing).tint(.white), persist: persist)
            VStack(spacing: 0) {
                header
                Spacer()
                footer
            }
            .disabled(shooting || importing)
            .tint(.white).foregroundStyle(.white)
        }
    }

    @ViewBuilder private var cameraAccessory: some View {
        if let adding, !shooting, let record = store.record(adding) {
            HStack(spacing: 12) {
                if let page = record.pages.first {
                    PageThumbnail(page: page).frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("追加先").font(.seed(.footnote)).foregroundStyle(.white.opacity(0.8))
                    Text(record.title).font(.seed(.subheadline)).lineLimit(2).truncationMode(.middle)
                }
                .accessibilityElement(children: .combine)
                Button {
                    if cameraOrigin == .record(adding) { closeCamera() } else { self.adding = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 24))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("ページ追加をやめる")
            }
            .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 8)
            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 18))
        } else if !shooting, let id = last, let recent = store.record(id) {
            VStack(spacing: 2) {
                if let page = recent.pages.first(where: { $0.id == recentPageID }),
                   let selection = FamilySelection(record: recent, page: page) {
                    QuickAlbums(selection: selection).id(selection.id)
                }
                HStack(spacing: 22) {
                    Button { openCamera(addingTo: id) } label: {
                        PaperLabel(title: recent.needsBack ? "裏面を撮る" : "ページ追加", icon: .pocketAddPage, size: 26)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    if let page = recent.pages.first(where: { $0.id == recentPageID }) {
                        if page.qrCodes?.isEmpty == false {
                            Button { show(.detail(id, page: page.id)) } label: {
                                Image(systemName: "qrcode").iconTarget()
                            }.accessibilityLabel("QRコードを確認")
                        }
                        Button { sharePhoto(recent, page) } label: {
                            Image(systemName: "square.and.arrow.up").iconTarget()
                        }.accessibilityLabel("この写真を共有")
                    }
                }
                .font(.seed(.subheadline))
                .padding(.horizontal, 18)
            }.background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private var header: some View {
        BrandBar(onCamera: true, back: cameraOrigin == nil ? nil : closeCamera, family: { present(.family) }) { actions }
    }

    private var importTitle: String { adding == nil ? "写真を取り込む" : "写真をページとして追加" }

    private func choosePhotos() {
        importTarget = adding
        picker = true
    }

    @ViewBuilder private var actions: some View {
        if VNDocumentCameraViewController.isSupported {
            Button("書類をスキャン", systemImage: "doc.viewfinder") { scanning = true }
                .disabled(importing)
        }
        Button(importTitle, systemImage: "photo.on.rectangle", action: choosePhotos)
        if cameraVisible {
            Button("期限を見る", systemImage: "calendar") { show(.due) }
        }
        Button("設定", systemImage: "gearshape") { present(.preferences) }
    }

    private var shownThumbnail: CapturePage? {
        if let last, let recent = store.record(last),
           let page = recent.pages.first(where: { $0.id == recentPageID }) { return page }
        return nil
    }

    private var footer: some View {
        HStack {
            Button { show(.archive) } label: {
                VStack(spacing: 6) {
                    if let newest = shownThumbnail {
                        PageThumbnail(page: newest)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.75)))
                    } else {
                        PaperIcon(.pocketTray, size: 36)
                    }
                    Text("一覧")
                }.frame(width: 72, height: 78).contentShape(Rectangle())
            }.accessibilityLabel("撮ったものの一覧").accessibilityIdentifier("archive")
            Spacer()
            Button { show(.search) } label: {
                VStack(spacing: 6) {
                    PaperIcon(.pocketSearch, size: 36)
                    Text("探す")
                }.frame(width: 72, height: 78).contentShape(Rectangle())
            }.accessibilityLabel("探す").accessibilityIdentifier("search")
        }
        .font(.seed(.footnote, weight: .semibold)).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 40).padding(.bottom, 18)
    }

    private func updateWidget() {
        ObotokWidgetSnapshot.update(store.savedWidgetDeadlines)
    }

    private func consumeIntent() {
        if let url = ObotokEntry.takeURL() { route(url) }
    }

    private func route(_ url: URL) {
        guard url.scheme == "obotok" else { return }
        // The most recent entry request wins after the current action finishes.
        if shooting || familyPickerOpen || picker || scanning || importing {
            deferredEntry = url
            return
        }
        switch url.host {
        case "capture": show(.capture)
        case "search": show(.search)
        case "due": show(.due)
        case "family": present(.family)
        case "archive": show(.archive)
        case "record":
            if let id = UUID(uuidString: url.lastPathComponent) {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                func value(_ name: String) -> UUID? {
                    query?.first(where: { $0.name == name })?.value.flatMap(UUID.init(uuidString:))
                }
                show(.detail(id, page: value("page"), event: value("event")))
            }
        default: break
        }
    }

    private func present(_ destination: HomeSheet) {
        last = nil
        sheet = destination
    }

    private func show(_ destination: Destination) {
        if destination == .capture { deferredCamera = false }
        adding = nil
        picker = false
        last = nil
        sheet = nil
        cameraOrigin = nil
        archiveID = UUID()
        screen = destination
    }

    private func openCamera(addingTo id: UUID? = nil) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
        deferredCamera = false
        last = nil
        adding = id
        if !cameraVisible { cameraOrigin = id.map(CameraOrigin.record) ?? .archive }
    }

    private func closeCamera() {
        guard !shooting, !albums.sending else { return }
        last = nil
        adding = nil
        cameraOrigin = nil
    }

    private func sharePhoto(_ record: CaptureRecord, _ page: CapturePage) {
        guard let selection = FamilySelection(record: record, page: page) else { return }
        familyPickerOpen = true
        outgoing = selection
    }

    @MainActor
    private func persist(_ data: Data) async throws {
        let source = shotID
        let destination = shotTarget
        let id = try await store.capture(data, addingTo: destination, sourceID: source)
        sound.play(.saved)
        recentPageID = source
        shotTarget = nil
        adding = nil
        last = id
        toast = UUID()
    }

    private func ingest(_ batch: [PhotosPickerItem], target: UUID?) async {
        defer { importTask = nil }
        var saved = 0
        var addedPage: UUID?
        var failed = [String]()
        for (index, item) in batch.enumerated() {
            if Task.isCancelled { break }
            importProgress = "取り込み中　\(index + 1) / \(batch.count)"
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw ArchiveError.unsupportedImage
                }
                try Task.checkCancellation()
                let page = UUID()
                _ = try await store.capture(data, addingTo: target, sourceID: page)
                addedPage = page
                saved += 1
            } catch {
                if Task.isCancelled { break }
                failed.append(String(index + 1))
            }
        }
        if saved > 0 { adding = nil; last = nil }
        if Task.isCancelled {
            error = saved == 0
                ? "取り込みを止めました。保存した写真はありません。"
                : "取り込みを止めました。\(batch.count)枚のうち\(saved)枚を保存しました。"
        } else if saved == 0 {
            error = "写真を取り込めませんでした。元の写真は変更していません。写真の形式とiPhoneの空き容量を確認してください。"
        } else if !failed.isEmpty {
            error = "\(batch.count)枚のうち\(saved)枚を保存しました。\(failed.joined(separator: "、"))枚目は取り込めませんでした。元の写真は変更していません。"
        } else {
            sound.play(.saved)
            guard deferredEntry == nil else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if let target, cameraOrigin == .record(target) { closeCamera() }
            else { show(target.map { .detail($0, page: addedPage) } ?? .archive) }
        }
    }

    private func drainInbox() async {
        guard !activeInbox else { return }
        activeInbox = true
        defer { activeInbox = false }
        do {
            let entries = try await Task.detached { try ImportInbox.pending() }.value
            for entry in entries {
                if Task.isCancelled { return }
                do {
                    let data = try await Task.detached { try entry.read() }.value
                    _ = try await store.capture(data, sourceID: entry.id, capturedAt: entry.capturedAt)
                    try await Task.detached { try entry.remove() }.value
                } catch { self.error = "ほかのアプリからの取り込みが終わっていません。次にObotokを開くと、残りの写真をもう一度取り込みます。" }
            }
        } catch {
            #if !targetEnvironment(simulator)
            self.error = "ほかのアプリから受け取った写真を開けません。Obotokを開き直してください。"
            #endif
        }
    }
}

extension View {
    func privacyCover() -> some View { modifier(PrivacyCover()) }
}

private struct PrivacyCover: ViewModifier {
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content.overlay {
            if phase != .active { Rectangle().fill(Paper.desk).ignoresSafeArea().accessibilityHidden(true) }
        }
    }
}

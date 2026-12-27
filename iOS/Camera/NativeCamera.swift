import SwiftUI
import AVFoundation
import AVKit

// All session changes, including start/stop, run in order on one queue.
// The preview layer and hardware shutter interaction live on the main thread.
private final class CameraEngine: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    enum State { case starting, live, denied, unavailable, interrupted }
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "jp.obotok.camera", qos: .userInitiated)
    private var device: AVCaptureDevice?
    private var wantsCamera = false
    private var requestID: Int64?
    private var completion: ((Data?) -> Void)?
    private var observers: [NSObjectProtocol] = []
    @Published private(set) var state = State.starting
    @Published private(set) var hasTorch = false
    @Published private(set) var light = false

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
                                            object: session, queue: nil) { [weak self] _ in
            self?.publish(.interrupted)
        })
        for name in [AVCaptureSession.interruptionEndedNotification, AVCaptureSession.runtimeErrorNotification] {
            observers.append(center.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    if name == AVCaptureSession.runtimeErrorNotification { self.finish(nil) }
                    if self.wantsCamera { self.startIfNeeded() }
                }
            })
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func setActive(_ active: Bool) {
        queue.async { [self] in
            self.wantsCamera = active
            if !active {
                self.torch(false)
                if self.completion == nil && self.session.isRunning { self.session.stopRunning() }
                return
            }
            #if targetEnvironment(simulator)
            self.publish(.unavailable)
            return
            #else
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: self.startIfNeeded()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                    self?.queue.async { [weak self] in
                        guard let self, self.wantsCamera else { return }
                        if allowed { self.startIfNeeded() } else { self.publish(.denied) }
                    }
                }
            default: self.publish(.denied)
            }
            #endif
        }
    }

    private func publish(_ state: State) {
        DispatchQueue.main.async { self.state = state }
    }

    private func startIfNeeded() {
        guard wantsCamera else { return }
        if device == nil {
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera) else { publish(.unavailable); return }
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard session.canAddInput(input) else {
                session.commitConfiguration(); publish(.unavailable); return
            }
            session.addInput(input)
            guard session.canAddOutput(output) else {
                session.removeInput(input); session.commitConfiguration(); publish(.unavailable); return
            }
            session.addOutput(output)
            output.maxPhotoQualityPrioritization = .balanced
            session.commitConfiguration()
            device = camera
            DispatchQueue.main.async { self.hasTorch = camera.hasTorch }
        }
        if !session.isRunning { session.startRunning() }
        publish(session.isRunning && !session.isInterrupted ? .live : .interrupted)
    }

    func toggleTorch() { queue.async { self.torch(self.device?.torchMode != .on) } }

    private func torch(_ on: Bool) {
        guard let device, device.hasTorch, device.isTorchModeSupported(on ? .on : .off) else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.torchMode = on ? .on : .off
            DispatchQueue.main.async { self.light = on }
        } catch { DispatchQueue.main.async { self.light = false } }
    }

    func adjust(at point: CGPoint? = nil, zoom: CGFloat? = nil) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if let point {
                if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusPointOfInterest = point
                    device.focusMode = .continuousAutoFocus
                }
                if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .continuousAutoExposure
                }
            }
            if let zoom {
                device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, zoom))
            }
        }
    }

    func takePhoto(rotation: CGFloat, deliver: @escaping (Data?) -> Void) {
        queue.async {
            guard self.wantsCamera, self.session.isRunning, self.completion == nil, let connection = self.output.connection(with: .video),
                  connection.isActive else { DispatchQueue.main.async { deliver(nil) }; return }
            if connection.isVideoRotationAngleSupported(rotation) { connection.videoRotationAngle = rotation }
            let settings = self.output.availablePhotoCodecTypes.contains(.hevc)
                ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .balanced
            settings.isShutterSoundSuppressionEnabled = self.output.isShutterSoundSuppressionSupported
            self.requestID = settings.uniqueID
            self.completion = deliver
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    private func finish(_ data: Data?) {
        let callback = completion
        completion = nil
        requestID = nil
        DispatchQueue.main.async { callback?(data) }
        if !wantsCamera && session.isRunning { session.stopRunning() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let id = photo.resolvedSettings.uniqueID
        queue.async { if id == self.requestID { self.finish(data) } }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async { if id == self.requestID { self.finish(nil) } }
    }
}

private final class Viewfinder: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onRelease: (() -> Void)?
    lazy var shutter = AVCaptureEventInteraction { [weak self] event in
        if event.phase == .ended { self?.onRelease?() }
    }
    var rotation: AVCaptureDevice.RotationCoordinator?
    var engine: CameraEngine?
    var zoom: CGFloat = 1
    var startZoom: CGFloat = 1

    func bind(_ engine: CameraEngine) {
        self.engine = engine
        preview.session = engine.session
        preview.videoGravity = .resizeAspect
        addInteraction(shutter)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let connection = preview.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    @objc private func focus(_ tap: UITapGestureRecognizer) {
        let center = tap.location(in: self)
        engine?.adjust(at: preview.captureDevicePointConverted(fromLayerPoint: center))
        let reticle = UIView(frame: CGRect(x: 0, y: 0, width: 62, height: 62))
        reticle.isUserInteractionEnabled = false
        reticle.center = center
        reticle.layer.borderWidth = 1.5
        reticle.layer.cornerRadius = 10
        reticle.layer.borderColor = UIColor.systemYellow.cgColor
        addSubview(reticle)
        UIView.animate(withDuration: 0.25, delay: 0.65, animations: { reticle.alpha = 0 },
                       completion: { _ in reticle.removeFromSuperview() })
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { startZoom = zoom }
        zoom = min(6, max(1, gesture.scale * startZoom))
        engine?.adjust(zoom: zoom)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let engine: CameraEngine
    let enabled: Bool
    let take: (CGFloat) -> Void
    let linked: (Viewfinder) -> Void
    func makeUIView(context: Context) -> Viewfinder {
        let view = Viewfinder()
        view.bind(engine)
        linked(view)
        return view
    }
    func updateUIView(_ view: Viewfinder, context: Context) {
        view.shutter.isEnabled = enabled
        view.onRelease = { [weak view] in take(view?.rotation?.videoRotationAngleForHorizonLevelCapture ?? 90) }
        view.setNeedsLayout()
    }
    static func dismantleUIView(_ view: Viewfinder, coordinator: ()) {
        view.shutter.isEnabled = false
        view.preview.session = nil
    }
}

private final class PreviewLink: ObservableObject { weak var view: Viewfinder? }

extension Color {
    static let shutter = Color(red: 1, green: 220 / 255, blue: 86 / 255)
}

struct NativeCamera<Accessory: View>: View {
    let enabled: Bool
    var willCapture: () -> Void = {}
    var didFinish: () -> Void = {}
    var photoImport: (title: String, action: () -> Void)?
    let accessory: Accessory
    let persist: @MainActor (Data) async throws -> Void
    #if OBOTOK_APP
    @State private var backgroundID: UIBackgroundTaskIdentifier = .invalid
    #endif
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var engine = CameraEngine()
    @StateObject private var preview = PreviewLink()
    @State private var busy = false
    @State private var unsaved: Data?
    @State private var note = ""
    @State private var revision = 0
    @State private var retry = false
    private var live: Bool { enabled && scene == .active }
    private var canShoot: Bool { live && engine.state == .live && !busy && unsaved == nil }
    private let accent = Color.shutter

    var body: some View {
        ZStack {
            Color(red: 9 / 255, green: 40 / 255, blue: 37 / 255).ignoresSafeArea()
            VStack(spacing: 0) {
                ZStack {
                    CameraPreview(engine: engine, enabled: canShoot, take: take, linked: { preview.view = $0 })
                        .aspectRatio(3.0 / 4, contentMode: .fit)
                        .accessibilityHidden(true)
                        .overlay { guides.padding(12) }
                        .overlay(alignment: .topLeading) {
                            if engine.hasTorch && engine.state == .live {
                                Button { engine.toggleTorch() } label: {
                                    Image(systemName: engine.light ? "flashlight.on.fill" : "flashlight.off.fill")
                                        .font(.system(size: 20)).foregroundStyle(engine.light ? accent : .white)
                                        .frame(width: 46, height: 46).background(.black.opacity(0.62), in: Circle())
                                }
                                .padding(24)
                                .accessibilityLabel(engine.light ? "ライトを消す" : "ライトをつける")
                            }
                        }
                        .opacity(engine.state == .live ? 1 : 0)
                        .allowsHitTesting(engine.state == .live)
                    if engine.state != .live {
                        ViewThatFits(in: .vertical) {
                            status.fixedSize(horizontal: false, vertical: true)
                            ScrollView { status.frame(maxWidth: .infinity) }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(red: 7 / 255, green: 30 / 255, blue: 28 / 255))
                        .overlay { guides }
                        .padding(.horizontal, 24)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if OBOTOK_APP
                .padding(.top, engine.state == .live ? 56 : 86)
                #endif
                VStack(spacing: 8) {
                    accessory
                    if !note.isEmpty {
                        Text(note).font(.custom("LINESeedJPApp_TTF-Regular", size: 15, relativeTo: .subheadline))
                            .padding(.vertical, 6).padding(.horizontal, 13)
                            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 18))
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .frame(minHeight: 58, alignment: .bottom)
                Button { take(preview.view?.rotation?.videoRotationAngleForHorizonLevelCapture ?? 90) } label: {
                    ZStack {
                        Circle().stroke(canShoot ? .white : Color(red: 0.59, green: 0.66, blue: 0.62), lineWidth: 2)
                        Circle().fill(canShoot ? accent : Color(red: 0.41, green: 0.49, blue: 0.46))
                            .padding(busy ? 13 : 4.5)
                        if busy { ProgressView().tint(.black) }
                    }.frame(width: 65, height: 65).contentShape(Circle())
                }
                .accessibilityLabel("撮る").accessibilityIdentifier("capture")
                .disabled(!canShoot)
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white)
        .onChange(of: live, initial: true) { _, value in engine.setActive(value) }
        .onDisappear { engine.setActive(false) }
        .task(id: revision) {
            if !note.isEmpty {
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { note = "" }
            }
        }
        .alert("まだ保存できていません", isPresented: $retry) {
            Button("もう一度保存") { if let data = unsaved { save(data) } }
            Button("この写真を破棄", role: .destructive) { unsaved = nil; didFinish() }
        } message: { Text("写真は一時的に保持しています。空き容量とロック解除を確認し、アプリを閉じる前に再試行してください。") }
    }

    private var guides: some View {
        GeometryReader { geometry in
            Path { path in
                for x in [CGFloat(1.5), geometry.size.width - 1.5] {
                    for y in [CGFloat(1.5), geometry.size.height - 1.5] {
                        path.move(to: CGPoint(x: x, y: y + (y < 2 ? 28 : -28)))
                        path.addLine(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x + (x < 2 ? 28 : -28), y: y))
                    }
                }
            }.stroke(accent, lineWidth: 3)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private var status: some View {
        switch engine.state {
        case .starting: ProgressView().tint(.white)
        case .live: EmptyView()
        case .denied, .unavailable, .interrupted:
            VStack(spacing: 16) {
                if typeSize.isAccessibilitySize {
                    importButton
                } else {
                    PhotoStack().frame(width: 102, height: 112).padding(.top, 12).padding(.bottom, 22)
                }
                cameraIssue
                if !typeSize.isAccessibilitySize { importButton }
            }
            .multilineTextAlignment(.center)
            .font(.custom("LINESeedJPApp_TTF-Regular", size: 15, relativeTo: .subheadline))
        }
    }

    @ViewBuilder private var cameraIssue: some View {
        if engine.state == .denied {
            #if OBOTOK_APP
            Text("カメラの使用が許可されていません")
            Button("設定を開く") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
            #else
            Text("ロックを解除して、設定でカメラを許可してください。")
            #endif
        } else {
            #if targetEnvironment(simulator) && OBOTOK_APP
            Text(typeSize.isAccessibilitySize ? "撮影できません" : "シミュレータでは撮影できません")
                .foregroundStyle(Color(red: 0.78, green: 0.87, blue: 0.84))
            #else
            Text("カメラを使えません")
            Button { engine.setActive(live) } label: {
                Text("再接続").frame(minHeight: 44).contentShape(Rectangle())
            }.foregroundStyle(accent)
            #endif
        }
    }

    @ViewBuilder private var importButton: some View {
        if let photoImport {
            Button(action: photoImport.action) {
                ViewThatFits(in: .horizontal) {
                    Label(photoImport.title, systemImage: "photo.on.rectangle")
                    Text(photoImport.title)
                    Text("写真を選ぶ")
                }
                #if OBOTOK_APP
                .font(.custom("LINESeedJPApp_TTF-Bold", size: 17, relativeTo: .body))
                #endif
                .foregroundStyle(Color(red: 0.08, green: 0.24, blue: 0.20))
                .padding(.horizontal, 22).padding(.vertical, 10)
                .frame(minHeight: 58)
                .background(accent, in: RoundedRectangle(cornerRadius: 13))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(photoImport.title)
            .disabled(!live || busy || unsaved != nil)
        }
    }

    private func take(_ angle: CGFloat) {
        guard canShoot else { return }
        busy = true
        willCapture()
        beginSaveWindow()
        note = ""
        engine.takePhoto(rotation: angle) { data in
            guard let data else {
                busy = false
                endSaveWindow()
                didFinish()
                note = "撮れませんでした。もう一度撮ってください"
                UIAccessibility.post(notification: .announcement, argument: note)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                revision += 1
                return
            }
            save(data)
        }
    }

    private func beginSaveWindow() {
        #if OBOTOK_APP
        if backgroundID == .invalid {
            backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Save capture") {
                Task { @MainActor in endSaveWindow() }
            }
        }
        #endif
    }

    private func endSaveWindow() {
        #if OBOTOK_APP
        if backgroundID != .invalid {
            let token = backgroundID
            backgroundID = .invalid
            UIApplication.shared.endBackgroundTask(token)
        }
        #endif
    }

    private func save(_ data: Data) {
        beginSaveWindow()
        busy = true
        Task { @MainActor in
            defer { busy = false; endSaveWindow() }
            do {
                try await persist(data)
                unsaved = nil
                didFinish()
                note = "保存しました"
                UIAccessibility.post(notification: .announcement, argument: note)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                revision += 1
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                unsaved = data
                retry = true
            }
        }
    }
}

private struct PhotoStack: View {
    var body: some View {
        let paper = Color(red: 1, green: 0.99, blue: 0.95)
        let ink = Color(red: 0.08, green: 0.24, blue: 0.20)
        ZStack {
            paper.rotationEffect(.degrees(23))
            Color.shutter.rotationEffect(.degrees(11))
            Canvas { context, _ in
                context.fill(Path(CGRect(x: 0, y: 0, width: 102, height: 112)), with: .color(paper))
                context.fill(Path(CGRect(x: 6, y: 6, width: 90, height: 84)),
                             with: .color(Color(red: 0.75, green: 0.86, blue: 0.83)))
                context.fill(Path(ellipseIn: CGRect(x: 50, y: 16, width: 30, height: 30)), with: .color(.shutter))
                let distant = Path { path in
                    path.move(to: CGPoint(x: 6, y: 81))
                    path.addLine(to: CGPoint(x: 53, y: 53))
                    path.addQuadCurve(to: CGPoint(x: 76, y: 52), control: CGPoint(x: 66, y: 47))
                    path.addLine(to: CGPoint(x: 96, y: 58))
                    path.addLine(to: CGPoint(x: 96, y: 90))
                    path.addLine(to: CGPoint(x: 6, y: 90))
                }
                context.fill(distant, with: .color(Color(red: 0.40, green: 0.61, blue: 0.51)))
                let hill = Path { path in
                    path.move(to: CGPoint(x: 6, y: 59))
                    path.addQuadCurve(to: CGPoint(x: 47, y: 65), control: CGPoint(x: 25, y: 45))
                    path.addQuadCurve(to: CGPoint(x: 96, y: 71), control: CGPoint(x: 69, y: 85))
                    path.addLine(to: CGPoint(x: 96, y: 90))
                    path.addLine(to: CGPoint(x: 6, y: 90))
                }
                context.fill(hill, with: .color(ink))
                context.fill(Path(CGRect(x: 14, y: 100, width: 26, height: 2.8)), with: .color(ink))
            }
        }
        .rotationEffect(.degrees(-6)).shadow(color: .black.opacity(0.25), radius: 5, y: 3)
        .accessibilityHidden(true)
    }
}

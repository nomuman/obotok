import SwiftUI
import AVFoundation
import AVKit
import CoreImage

private extension AVCaptureConnection {
    func usePortraitFraming() {
        if isVideoRotationAngleSupported(90) { videoRotationAngle = 90 }
    }
}

// All session changes, including start/stop, run in order on one queue.
// The preview layer and hardware shutter interaction live on the main thread.
final class CameraEngine: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    enum State { case starting, live, denied, unavailable, interrupted }
    let session: AVCaptureSession
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "jp.obotok.camera", qos: .userInitiated)
    private var device: AVCaptureDevice?
    private var wantsCamera = false
    private var requestID: Int64?
    private var completion: ((Data?) -> Void)?
    private var detachPreview: (@MainActor @Sendable () -> Void)?
    private var observers: [NSObjectProtocol] = []
    @Published private(set) var state = State.starting
    @Published private(set) var hasTorch = false
    @Published private(set) var light = false

    init(session: AVCaptureSession = AVCaptureSession()) {
        self.session = session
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
        guard active else { stop(); return }
        queue.async { [self] in
            self.wantsCamera = true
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

    func stop(detaching preview: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async { [self] in
            if let preview { detachPreview = preview }
            if wantsCamera { torch(false) }
            wantsCamera = false
            stopIfIdle()
        }
    }

    private func stopIfIdle() {
        guard !wantsCamera, completion == nil else { return }
        if session.isRunning { session.stopRunning() }
        if let detachPreview {
            self.detachPreview = nil
            DispatchQueue.main.async(execute: detachPreview)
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

    func takePhoto(deliver: @escaping (Data?) -> Void) {
        queue.async {
            guard self.wantsCamera, self.session.isRunning, self.completion == nil, let connection = self.output.connection(with: .video),
                  connection.isActive else { DispatchQueue.main.async { deliver(nil) }; return }
            connection.usePortraitFraming()
            let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                           kCVPixelFormatType_32BGRA]
            let pixelFormat = formats.first(where: self.output.availablePhotoPixelFormatTypes.contains)
            let settings = pixelFormat.map { AVCapturePhotoSettings(format: [kCVPixelBufferPixelFormatTypeKey as String: $0]) }
                ?? AVCapturePhotoSettings()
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
        stopIfIdle()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        queue.async {
            guard id == self.requestID else { return }
            let data = autoreleasepool { error == nil ? self.squarePhoto(photo) : nil }
            self.finish(data)
        }
    }

    private func squarePhoto(_ photo: AVCapturePhoto) -> Data? {
        let image: CIImage
        if let buffer = photo.pixelBuffer {
            image = CIImage(cvPixelBuffer: buffer)
        } else if let pixels = photo.cgImageRepresentation() {
            image = CIImage(cgImage: pixels)
        } else { return nil }
        let value = photo.metadata[kCGImagePropertyOrientation as String] as? UInt32
        let orientation = value.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        return SquarePhoto.encode(image, orientation: orientation, preferHEIC: output.availablePhotoCodecTypes.contains(.hevc))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async { if id == self.requestID { self.finish(nil) } }
    }
}

final class Viewfinder: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onRelease: (() -> Void)?
    lazy var shutter = AVCaptureEventInteraction { [weak self] event in
        if event.phase == .ended { self?.onRelease?() }
    }
    var engine: CameraEngine?
    var zoom: CGFloat = 1
    var startZoom: CGFloat = 1

    func bind(_ engine: CameraEngine) {
        self.engine = engine
        preview.session = engine.session
        preview.videoGravity = .resizeAspectFill
        clipsToBounds = true
        addInteraction(shutter)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard engine != nil, shutter.isEnabled else { return }
        preview.connection?.usePortraitFraming()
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

struct CameraPreview: UIViewRepresentable {
    let engine: CameraEngine
    let enabled: Bool
    let take: () -> Void
    func makeUIView(context: Context) -> Viewfinder {
        let view = Viewfinder()
        view.bind(engine)
        return view
    }
    func updateUIView(_ view: Viewfinder, context: Context) {
        view.shutter.isEnabled = enabled
        view.onRelease = take
        view.setNeedsLayout()
    }
    static func dismantleUIView(_ view: Viewfinder, coordinator: ()) {
        view.onRelease = nil
        view.shutter.isEnabled = false
        view.engine?.stop { view.preview.session = nil }
        view.engine = nil
    }
}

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
    @State private var busy = false
    @State private var unsaved: Data?
    @State private var note = ""
    @State private var revision = 0
    @State private var retry = false
    private var live: Bool { enabled && scene == .active }
    private var canShoot: Bool { live && engine.state == .live && !busy && unsaved == nil }
    #if OBOTOK_APP
    @Environment(\.appTheme) private var theme
    private var accent: Color { Paper.sun.color(for: theme) }
    private var background: Color { Paper.camera.color(for: theme) }
    private var buttonText: Color { Paper.print.color(for: theme) }
    #else
    private let accent = Color.shutter
    private let background = Color(red: 9 / 255, green: 40 / 255, blue: 37 / 255)
    private let buttonText = Color(red: 0.08, green: 0.24, blue: 0.20)
    #endif

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 0) {
                ZStack {
                    CameraPreview(engine: engine, enabled: canShoot, take: take)
                        .accessibilityHidden(true)
                        .overlay { guides }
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
                        .background(background.brightness(-0.04))
                        .overlay { guides }
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .padding(.horizontal, engine.state == .live ? 0 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if OBOTOK_APP
                .padding(.top, engine.state == .live ? 56 : 86)
                #endif
                .animation(.easeInOut(duration: 0.2), value: engine.state == .live)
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
                Button(action: take) {
                    ZStack {
                        Circle().stroke(canShoot ? .white : Color(red: 0.59, green: 0.66, blue: 0.62), lineWidth: 2)
                        Circle().fill(canShoot ? accent : Color(red: 0.41, green: 0.49, blue: 0.46))
                            .padding(busy ? 13 : 4.5)
                        if busy { ProgressView().tint(.black) }
                    }.frame(width: 65, height: 65).contentShape(Circle())
                }
                .animation(.easeOut(duration: 0.14), value: busy)
                .accessibilityLabel("撮る").accessibilityIdentifier("capture")
                .disabled(!canShoot)
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white)
        .onChange(of: live, initial: true) { _, value in engine.setActive(value) }
        .onDisappear { engine.stop() }
        .task(id: revision) {
            if !note.isEmpty {
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { note = "" }
            }
        }
        .alert("写真を保存できませんでした", isPresented: $retry) {
            Button("もう一度保存") { if let data = unsaved { save(data) } }
            Button("この写真を破棄", role: .destructive) { unsaved = nil; didFinish() }
        } message: { Text("アプリを閉じると写真が消えることがあります。ロックを解除して空き容量を確認し、「もう一度保存」を押してください。") }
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
                    #if OBOTOK_APP
                    Image(decorative: theme.asset("FirstPhoto")).resizable().scaledToFit()
                        .frame(width: 156, height: 126).padding(.vertical, 10)
                        .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
                        .accessibilityHidden(true)
                    #else
                    PhotoStack().frame(width: 102, height: 112).padding(.top, 12).padding(.bottom, 22)
                    #endif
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
            Text("撮影するには「設定」でカメラの使用を許可してください。")
            Button("設定を開く") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
            #else
            Text("ロックを解除し、「設定」でObotokにカメラの使用を許可してください。")
            #endif
        } else {
            #if targetEnvironment(simulator) && OBOTOK_APP
            Text(typeSize.isAccessibilitySize ? "撮影できません" : "シミュレータでは撮影できません")
                .foregroundStyle(.white.opacity(0.84))
            #else
            Text("カメラを使えません")
            Button { engine.setActive(live) } label: {
                Text("カメラを開き直す").frame(minHeight: 44).contentShape(Rectangle())
            }.foregroundStyle(accent)
            #endif
        }
    }

    @ViewBuilder private var importButton: some View {
        if let photoImport {
            Button(action: photoImport.action) {
                ViewThatFits(in: .horizontal) {
                    #if OBOTOK_APP
                    Label { Text(photoImport.title) } icon: { PaperIcon(.pocketPhotos, size: 28) }
                    #else
                    Label(photoImport.title, systemImage: "photo.on.rectangle")
                    #endif
                    Text(photoImport.title)
                    Text("写真を選ぶ")
                }
                #if OBOTOK_APP
                .font(.custom("LINESeedJPApp_TTF-Bold", size: 17, relativeTo: .body))
                #endif
                .foregroundStyle(buttonText)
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

    private func take() {
        guard canShoot else { return }
        busy = true
        willCapture()
        beginSaveWindow()
        note = ""
        engine.takePhoto { data in
            guard let data else {
                busy = false
                endSaveWindow()
                didFinish()
                note = "撮影できませんでした。もう一度撮ってください。"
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
            paper.offset(x: 12, y: -12)
            Color.shutter.offset(x: 6, y: -6)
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
        .offset(x: -6, y: 6).shadow(color: .black.opacity(0.25), radius: 5, y: 3)
        .accessibilityHidden(true)
    }
}

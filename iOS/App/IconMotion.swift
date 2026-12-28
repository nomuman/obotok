import SwiftUI
import UIKit

enum IconMotion: String, CaseIterable {
    case hello = "Hello"
    case camera = "Camera"
    case search = "Search"
    case calendar = "Calendar"
    case check = "Check"
    case pin = "Pin"

    var rows: Int { self == .hello ? 4 : 2 }

    var framesPerSecond: Int {
        switch self {
        case .hello: 24
        case .camera, .calendar: 36
        case .search, .check: 30
        case .pin: 32
        }
    }

    @MainActor private static var lastPlay: [Self: ContinuousClock.Instant] = [:]

    @MainActor func reserve(at now: ContinuousClock.Instant) -> Bool {
        if let last = Self.lastPlay[self], self == .hello || now - last < .seconds(10) { return false }
        if let latest = Self.lastPlay.values.max(), now - latest < .milliseconds(1500) { return false }
        Self.lastPlay[self] = now
        return true
    }

    var frameCount: Int { 4 * rows }

    func cell(_ index: Int) -> CGRect {
        let height = 1 / CGFloat(rows)
        return CGRect(x: CGFloat(index % 4) / 4, y: CGFloat(index / 4) * height, width: 0.25, height: height)
    }
}

private extension EnvironmentValues {
    @Entry var dockPressed = false
}

struct DockPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressStyle().makeBody(configuration: configuration)
            .environment(\.dockPressed, configuration.isPressed)
    }
}

extension View {
    func iconMotion(_ clip: IconMotion, when trigger: Bool = false) -> some View {
        modifier(IconPlayback(clip: clip, trigger: trigger))
    }
}

private struct IconPlayback: ViewModifier {
    let clip: IconMotion
    let trigger: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @Environment(\.dockPressed) private var pressed
    @State private var ticket: ContinuousClock.Instant?
    @State private var sheet: CGImage?
    @State private var played = false

    private var enabled: Bool { scene == .active && !reduceMotion }

    func body(content: Content) -> some View {
        content
            .opacity(sheet == nil ? 1 : 0)
            .overlay {
                if let sheet, let current = ticket {
                    IconSequence(clip: clip, sheet: sheet) {
                        if ticket == current { stop() }
                    }
                    .transition(.identity)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onChange(of: clip == .hello ? scene == .active : trigger || pressed, initial: true) { _, start in
                guard start, enabled, ticket == nil, pressed || !played,
                      !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
                let now = ContinuousClock.now
                guard clip.reserve(at: now) else { return }
                played = true
                ticket = now
            }
            .task(id: ticket) { [current = ticket] in
                guard let current else { return }
                if clip == .hello { try? await Task.sleep(for: .milliseconds(320)) }
                guard !Task.isCancelled, ticket == current else { return }
                guard let data = NSDataAsset(name: theme.asset("Motion" + clip.rawValue))?.data,
                      let image = UIImage(data: data),
                      let prepared = await image.byPreparingForDisplay()?.cgImage,
                      prepared.width % 4 == 0, prepared.height % clip.rows == 0 else {
                    if ticket == current { stop() }
                    return
                }
                guard !Task.isCancelled, ticket == current else { return }
                sheet = prepared
            }
            .onChange(of: enabled) { _, active in if !active { stop() } }
            .onChange(of: theme) { stop() }
            .onDisappear { stop() }
    }

    private func stop() {
        ticket = nil
        sheet = nil
    }
}

private struct IconSequence: UIViewRepresentable {
    let clip: IconMotion
    let sheet: CGImage
    let finished: @MainActor @Sendable () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isOpaque = false
        let count = clip.frameCount
        let animation = CAKeyframeAnimation(keyPath: "contentsRect")
        animation.values = (0..<count).map { NSValue(cgRect: clip.cell($0)) }
        animation.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
        animation.calculationMode = .discrete
        animation.duration = Double(count) / Double(clip.framesPerSecond)
        view.layer.contents = sheet
        view.layer.contentsRect = clip.cell(count - 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { Task { @MainActor in finished() } }
        view.layer.add(animation, forKey: "frames")
        CATransaction.commit()
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    static func dismantleUIView(_ view: UIView, coordinator: Void) {
        view.layer.removeAnimation(forKey: "frames")
        view.layer.contents = nil
    }
}

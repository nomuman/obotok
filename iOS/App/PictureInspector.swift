import SwiftUI
import UIKit

struct PhotoPreviewButton<Label: View>: View {
    let photo: UIImage
    let title: String
    @ViewBuilder let label: () -> Label
    @Namespace private var transition
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            label().matchedTransitionSource(id: "photo", in: transition)
        }
        .accessibilityLabel(title + "を拡大")
        .buttonStyle(PressStyle())
        .fullScreenCover(isPresented: $showing, onDismiss: PictureInspector.didClose) {
            PictureInspector(title: title, preview: photo)
                .privacyCover()
                .navigationTransition(.zoom(sourceID: "photo", in: transition))
        }
    }
}

struct PictureInspector: View {
    static func didClose() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.45)
    }

    let title: String
    let preview: UIImage?
    var load: (() async -> UIImage?)?
    @Environment(\.dismiss) private var dismiss
    @State private var original: UIImage?
    @State private var failed = false
    @State private var zoomed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if failed {
                Text("写真を開けませんでした").foregroundStyle(.white)
            } else if let photo = original ?? preview {
                ZoomableImage(image: photo, title: title, zoomed: $zoomed)
                    .privacySensitive()
            } else {
                PhotoProgress().tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.thinMaterial, in: Circle())
                    .environment(\.colorScheme, .dark)
                    .frame(width: 56, height: 56).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("写真を閉じる")
            .accessibilityIdentifier("closePhoto")
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .swipeBack(enabled: !zoomed) { dismiss() }
        .interactiveDismissDisabled(zoomed)
        .task {
            guard let load else { return }
            let photo = await load()
            guard !Task.isCancelled else { return }
            original = photo
            failed = photo == nil
        }
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let title: String
    @Binding var zoomed: Bool
    var mark: CGPoint?
    var place: ((CGPoint) -> Void)?

    func makeUIView(context: Context) -> ImageScrollView {
        let scroll = ImageScrollView()
        scroll.delegate = scroll
        scroll.isAccessibilityElement = true
        scroll.accessibilityTraits = [.image, .button]
        scroll.accessibilityLabel = title
        scroll.accessibilityIdentifier = "zoomablePhoto"
        scroll.updateAccessibility()
        scroll.maximumZoomScale = 10
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.photo.contentMode = .scaleAspectFit
        scroll.addSubview(scroll.photo)
        let tap = UITapGestureRecognizer(target: scroll, action: #selector(ImageScrollView.toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        if place != nil {
            let single = UITapGestureRecognizer(target: scroll, action: #selector(ImageScrollView.placeMark(_:)))
            single.require(toFail: tap)
            scroll.addGestureRecognizer(single)
        }
        scroll.zoomChanged = { zoomed = $0 }
        return scroll
    }

    func updateUIView(_ scroll: ImageScrollView, context: Context) {
        scroll.place = place
        if scroll.mark != mark {
            scroll.mark = mark
            scroll.setNeedsLayout()
        }
        if scroll.photo.image !== image {
            scroll.photo.image = image
            scroll.setNeedsLayout()
        }
    }

    final class ImageScrollView: UIScrollView, UIScrollViewDelegate {
        let photo = UIImageView()
        var zoomChanged: ((Bool) -> Void)?
        var mark: CGPoint?
        var place: ((CGPoint) -> Void)?
        private let ring = UIView()
        private var viewport = CGSize.zero
        private var enlarged = false

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let size = photo.image?.size, size.width > 0, size.height > 0,
                  bounds.width > 0, bounds.height > 0 else { return }
            if viewport != bounds.size {
                viewport = bounds.size
                setZoomScale(minimumZoomScale, animated: false)
                let fit = min(bounds.width / size.width, bounds.height / size.height)
                photo.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
                contentSize = photo.frame.size
            }
            photo.center = CGPoint(x: max(contentSize.width, bounds.width) / 2,
                                   y: max(contentSize.height, bounds.height) / 2)
            if let mark {
                if ring.superview == nil {
                    ring.frame.size = CGSize(width: 30, height: 30)
                    ring.isUserInteractionEnabled = false
                    ring.layer.borderWidth = 4
                    ring.layer.borderColor = UIColor.systemOrange.cgColor
                    ring.layer.cornerRadius = 15
                    ring.layer.shadowColor = UIColor.black.cgColor
                    ring.layer.shadowOpacity = 0.45
                    ring.layer.shadowRadius = 2
                    ring.layer.shadowOffset = .zero
                    addSubview(ring)
                }
                let point = CGPoint(x: mark.x * photo.bounds.width, y: mark.y * photo.bounds.height)
                ring.center = photo.convert(point, to: self)
            } else { ring.removeFromSuperview() }
        }

        @objc func placeMark(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: photo)
            guard photo.bounds.contains(point) else { return }
            place?(CGPoint(x: point.x / photo.bounds.width, y: point.y / photo.bounds.height))
            UISelectionFeedbackGenerator().selectionChanged()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let value = zoomScale > minimumZoomScale + 0.001
            if value != enlarged {
                enlarged = value
                updateAccessibility()
                zoomChanged?(value)
            }
        }

        func updateAccessibility() {
            accessibilityValue = enlarged ? "拡大中" : "全体表示"
            accessibilityHint = enlarged ? "写真全体を表示します" : "写真を拡大します"
        }

        override func accessibilityActivate() -> Bool {
            toggleZoom(at: CGPoint(x: photo.bounds.midX, y: photo.bounds.midY))
            return true
        }

        @objc func toggleZoom(_ tap: UITapGestureRecognizer) { toggleZoom(at: tap.location(in: photo)) }

        private func toggleZoom(at point: CGPoint) {
            let animate = !UIAccessibility.isReduceMotionEnabled
            if enlarged {
                setZoomScale(minimumZoomScale, animated: animate)
            } else {
                let width = bounds.width / 2.5
                let height = bounds.height / 2.5
                let x = min(max(0, point.x - width / 2), max(0, photo.bounds.width - width))
                let y = min(max(0, point.y - height / 2), max(0, photo.bounds.height - height))
                zoom(to: CGRect(x: x, y: y, width: width, height: height), animated: animate)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}

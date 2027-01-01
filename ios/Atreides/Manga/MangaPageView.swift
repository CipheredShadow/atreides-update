import SwiftUI
import UIKit

/// A page with what friends pinned to it.
final class MangaPageView: UIView {
    private let picture = UIImageView()
    private var spots: [CGPoint] = []
    private var pins: [UIButton] = []
    var onTap: (CGPoint) -> Void = { _ in }
    var onPin: (Int) -> Void = { _ in }
    /// With a point as a fraction of the picture, or nil while nothing can be pinned.
    var onHold: ((CGPoint) -> Void)?
    private(set) lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        addGestureRecognizer(tap)
        addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(held)))
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func show(_ image: UIImage?, name: String) {
        picture.image = image
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = name
        setNeedsLayout()
    }

    func show(_ spots: [CGPoint]) {
        guard spots != self.spots else { return }
        self.spots = spots
        pins.forEach { $0.removeFromSuperview() }
        pins = spots.indices.map { index in
            let pin = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.onPin(index) })
            pin.setImage(UIImage(systemName: "text.bubble.fill"), for: .normal)
            pin.tintColor = UIColor(Palette.accent)
            pin.backgroundColor = UIColor(Palette.card)
            pin.layer.cornerRadius = 16
            pin.accessibilityLabel = "Comment"
            addSubview(pin)
            return pin
        }
        setNeedsLayout()
    }

    /// Where the picture is, which can leave room at two sides.
    private var shown: CGRect {
        guard let size = picture.image?.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: (bounds.width - fitted.width) / 2, y: (bounds.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        for (pin, spot) in zip(pins, spots) {
            pin.frame = CGRect(x: shown.minX + spot.x * shown.width - 16, y: shown.minY + spot.y * shown.height - 16, width: 32, height: 32)
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) { onTap(gesture.location(in: window)) }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let onHold, picture.image != nil else { return }
        let point = gesture.location(in: self)
        guard shown.contains(point) else { return }
        onHold(CGPoint(x: (point.x - shown.minX) / shown.width, y: (point.y - shown.minY) / shown.height))
    }
}

/// - Parameter zooms: whether it can be enlarged with two fingers or a double tap.
struct MangaPage: UIViewRepresentable {
    let image: UIImage?
    let name: String
    let spots: [CGPoint]
    let zooms: Bool
    let onTap: (CGPoint) -> Void
    let onPin: (Int) -> Void
    let onHold: ((CGPoint) -> Void)?

    func makeUIView(context _: Context) -> UIView { zooms ? ZoomView() : MangaPageView() }

    func updateUIView(_ view: UIView, context _: Context) {
        guard let page = (view as? ZoomView)?.page ?? view as? MangaPageView else { return }
        page.show(image, name: name)
        page.show(spots)
        page.onTap = onTap
        page.onPin = onPin
        page.onHold = onHold
    }
}

private final class ZoomView: UIScrollView, UIScrollViewDelegate {
    let page = MangaPageView()

    init() {
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 4
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        addSubview(page)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
        page.tap.require(toFail: double)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1, page.frame.size != bounds.size {
            page.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
    }

    func viewForZooming(in _: UIScrollView) -> UIView? { page }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1 { return setZoomScale(1, animated: true) }
        let point = gesture.location(in: page)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

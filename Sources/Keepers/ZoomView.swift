import AppKit
import SwiftUI

/// Keeps the photo centred when it is smaller than the view.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        let f = doc.frame
        if r.width > f.width { r.origin.x = f.minX - (r.width - f.width) / 2 }
        if r.height > f.height { r.origin.y = f.minY - (r.height - f.height) / 2 }
        return r
    }
}

/// Native macOS scroll view: trackpad pinch zooms around the fingers, two-finger scroll pans.
final class PhotoScrollView: NSScrollView {
    let imageView = NSImageView()
    var currentKey: String?
    var currentImage: CGImage?
    var onZoomStart: (() -> Void)?
    private var imageSize: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentView = CenteringClipView()
        documentView = imageView
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageFrameStyle = .none
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 12
        hasHorizontalScroller = false
        hasVerticalScroller = false
        drawsBackground = false
        contentView.drawsBackground = false
        automaticallyAdjustsContentInsets = false
        NotificationCenter.default.addObserver(self, selector: #selector(zoomStarted),
                                               name: NSScrollView.willStartLiveMagnifyNotification, object: self)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func zoomStarted() { onZoomStart?() }

    func setImage(_ img: CGImage?, reset: Bool) {
        currentImage = img
        imageView.image = img.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        if reset {
            imageSize = img.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
            magnification = 1
            fitDocument()
        } else if let img, imageSize == .zero {
            imageSize = CGSize(width: img.width, height: img.height)
            fitDocument()
        }
    }

    override func layout() {
        super.layout()
        if magnification <= 1.0001 { fitDocument() }
    }

    private func fitDocument() {
        let avail = bounds.size
        guard imageSize.width > 0, imageSize.height > 0, avail.width > 0, avail.height > 0 else { return }
        let s = min(avail.width / imageSize.width, avail.height / imageSize.height)
        let size = CGSize(width: floor(imageSize.width * s), height: floor(imageSize.height * s))
        if imageView.frame.size != size { imageView.frame = CGRect(origin: .zero, size: size) }
        contentView.setBoundsOrigin(contentView.constrainBoundsRect(contentView.bounds).origin)
        reflectScrolledClipView(contentView)
    }
}

struct ZoomView: NSViewRepresentable {
    let key: String
    let image: CGImage?
    let onZoomStart: () -> Void

    func makeNSView(context: Context) -> PhotoScrollView { PhotoScrollView(frame: .zero) }

    func updateNSView(_ v: PhotoScrollView, context: Context) {
        v.onZoomStart = onZoomStart
        if v.currentKey != key {
            v.currentKey = key
            v.setImage(image, reset: true)
        } else if v.currentImage !== image, let image {
            v.setImage(image, reset: false)   // sharper version of the same photo; keep zoom
        }
    }
}

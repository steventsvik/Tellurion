#if os(macOS)
import AppKit
import Combine
import GhosttyKit
import SwiftUI

extension BoardController {
    // MARK: Camera

    /// Scrolls just enough to show the tile, keeping the zoom.
    func reveal(_ view: Ghostty.SurfaceView) {
        if let frame = model.frames[view.id] { revealRect(frame) }
    }

    /// Scrolls just enough to show a rect, keeping the zoom, in the part of the view above the
    /// agent bar.
    func revealRect(_ frame: CGRect) {
        guard let canvas,
              let origin = BoardCamera.reveal(frame, visible: canvas.documentVisibleRect, zoom: canvas.magnification,
                                              covered: assistantBarHeight, board: Self.boardSize,
                                              sides: Self.chrome.side, top: Self.chrome.top) else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            canvas.contentView.animator().setBoundsOrigin(origin)
        } completionHandler: { [weak self] in
            canvas.reflectScrolledClipView(canvas.contentView)
            self?.updateVisibility()
        }
    }

    /// Zooms in on a tile, sketch or card with a little room around it.
    func zoom(toNode id: UUID) {
        if let frame = model.frames[id] { zoom(toFit: frame.insetBy(dx: -40, dy: -40), animated: true) }
    }

    /// Zooms in on the tile at full size and puts the cursor in it.
    func focusTile(_ view: Ghostty.SurfaceView) {
        expandGroup(containing: view.id)
        raise(view)
        zoom(toNode: view.id)
        Ghostty.moveFocus(to: view)
    }

    func fitAll(animated: Bool = true) {
        let ids = Set(model.nodeIDs)
        guard let all = model.frames.filter({ ids.contains($0.key) }).values.boundingRect else { return }
        // Clear of the palettes and the top bar, as Auto Layout leaves it.
        zoom(toShow: all, animated: animated)
        fitDidStart(settling: animated ? 0.4 : 0)
    }

    func zoom(by factor: CGFloat) {
        guard let canvas else { return }
        let target = min(max(canvas.magnification * factor, canvas.minMagnification), canvas.maxMagnification)
        let visible = canvas.documentVisibleRect
        let center = CGPoint(x: visible.midX, y: visible.midY)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            canvas.animator().setMagnification(target, centeredAt: center)
        } completionHandler: { [weak self] in
            self?.zoomDidSettle()
        }
    }

    func zoomToActualSize() {
        guard let canvas else { return }
        if let view = focusedSurface, model.frames[view.id] != nil {
            zoom(toNode: view.id)
        } else {
            let visible = canvas.documentVisibleRect
            canvas.setMagnification(1, centeredAt: CGPoint(x: visible.midX, y: visible.midY))
            zoomDidSettle()
        }
    }

    /// Zooms so the rect fills the part of the view above the agent bar, centred there.
    func zoom(toFit rect: CGRect, animated: Bool) {
        guard let canvas else { return }
        // The clip view's frame is in points; its bounds would be in board points, scaled by the zoom.
        let size = canvas.contentView.frame.size
        guard let fit = BoardCamera.fit(rect, in: size, covered: assistantBarHeight,
                                        zooms: canvas.minMagnification...canvas.maxMagnification,
                                        board: Self.boardSize) else { return }
        // What the view shows afterwards, in board points. Fitting that rect sets the zoom and
        // scrolls there in one go; setMagnification(_:centeredAt:) would only zoom around the
        // point where it already is, and not move at all when the zoom is the same.
        let target = CGRect(origin: fit.origin, size: CGSize(width: size.width / fit.zoom, height: size.height / fit.zoom))
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.allowsImplicitAnimation = true
                canvas.animator().magnify(toFit: target)
            } completionHandler: { [weak self] in
                self?.zoomDidSettle()
            }
        } else {
            canvas.magnify(toFit: target)
            zoomDidSettle()
        }
    }

    /// A pinch or zoom ended.
    func zoomDidSettle() {
        guard let canvas else { return }
        if abs(model.zoom - canvas.magnification) > 0.001 { model.zoom = canvas.magnification }
        updateVisibility()
        scheduleSave()
    }

    /// Where the pointer is for the drag being handled, in window points (which don't move
    /// while the board scrolls under them).
    static var pointer: CGPoint? { NSApp.currentEvent?.locationInWindow }

    /// Dragging the empty board moves it under the pointer. `start` is from `pointer`.
    func pan(from start: CGPoint, origin: CGPoint) {
        guard let canvas, let now = Self.pointer else { return }
        let zoom = canvas.magnification
        let visible = canvas.contentView.bounds.size
        var next = CGPoint(x: origin.x - (now.x - start.x) / zoom, y: origin.y + (now.y - start.y) / zoom)
        next.x = min(max(next.x, 0), Self.boardSize.width - visible.width)
        next.y = min(max(next.y, 0), Self.boardSize.height - visible.height)
        canvas.contentView.scroll(to: next)
        canvas.reflectScrolledClipView(canvas.contentView)
    }

    var cameraOrigin: CGPoint { canvas?.contentView.bounds.origin ?? .zero }
}
#endif

#if os(macOS)
import AppKit
import Combine
import GhosttyKit
import SwiftUI

extension BoardController {
    static let minTileSize = CGSize(width: 280, height: 160)

    func move(id: UUID, to frame: CGRect) {
        model.frames[id] = clamp(frame)
    }

    func resize(id: UUID, to frame: CGRect) {
        var frame = frame
        frame.size.width = max(frame.width, Self.minTileSize.width)
        frame.size.height = max(frame.height, Self.minTileSize.height)
        model.frames[id] = clamp(frame)
    }

    /// Moves a group's tiles together, from where they were when the drag began.
    func moveGroup(_ start: [UUID: CGRect], by delta: CGSize) {
        guard let all = start.values.boundingRect else { return }
        // The group stops at the board's edge as one piece.
        let moved = clamp(all.offsetBy(dx: delta.width, dy: delta.height))
        let dx = moved.minX - all.minX, dy = moved.minY - all.minY
        var frames = model.frames
        for (id, frame) in start { frames[id] = frame.offsetBy(dx: dx, dy: dy) }
        model.frames = frames
    }

    // MARK: Snapping

    /// Where a dragged tile lands: its edges line up with nearby tiles' edges, or sit one gap
    /// beside them, when they come within a few points on screen. Returns the lines to show.
    func snap(_ rect: CGRect, for id: UUID, resizing: Bool) -> (rect: CGRect, guides: [(CGPoint, CGPoint)]) {
        let zoom = max(canvas?.magnification ?? 1, 0.08)
        let reach = 9 / zoom
        let others = model.nodeIDs.filter { $0 != id }.compactMap { model.frames[$0] }
            .filter { $0.insetBy(dx: -500, dy: -500).intersects(rect) }
        guard !others.isEmpty else { return (rect, []) }
        let gap = Self.gap

        // The best shift along one axis: (shift, the other tile, the snapped line).
        func best(_ edges: [CGFloat], _ targets: [(CGFloat, CGRect)]) -> (CGFloat, CGRect, CGFloat)? {
            var found: (CGFloat, CGRect, CGFloat)?
            for edge in edges {
                for (target, other) in targets {
                    let shift = target - edge
                    if abs(shift) <= reach, abs(shift) < abs(found?.0 ?? .infinity) { found = (shift, other, target) }
                }
            }
            return found
        }
        let xTargets = others.flatMap { o in [(o.minX, o), (o.maxX, o), (o.maxX + gap, o), (o.minX - gap, o)] }
        let yTargets = others.flatMap { o in [(o.minY, o), (o.maxY, o), (o.maxY + gap, o), (o.minY - gap, o)] }
        var result = rect
        var guides: [(CGPoint, CGPoint)] = []
        if let (shift, other, line) = best(resizing ? [rect.maxX] : [rect.minX, rect.maxX], xTargets) {
            if resizing { result.size.width += shift } else { result.origin.x += shift }
            let top = min(result.minY, other.minY) - 12, bottom = max(result.maxY, other.maxY) + 12
            guides.append((CGPoint(x: line, y: top), CGPoint(x: line, y: bottom)))
        }
        if let (shift, other, line) = best(resizing ? [rect.maxY] : [rect.minY, rect.maxY], yTargets) {
            if resizing { result.size.height += shift } else { result.origin.y += shift }
            let left = min(result.minX, other.minX) - 12, right = max(result.maxX, other.maxX) + 12
            guides.append((CGPoint(x: left, y: line), CGPoint(x: right, y: line)))
        }
        if resizing, result.width < Self.minTileSize.width || result.height < Self.minTileSize.height { return (rect, []) }
        return (result, guides)
    }

    /// A tile dropped mostly over another slides to the nearest free spot.
    /// `from`: where the drag began, so ⌘Z after a drop that changed its group puts it back.
    func settleDrop(id: UUID, from: CGRect? = nil) {
        defer { tileDidSettle() }
        if !model.groups.isEmpty { regroup(after: id, from: from) }
        guard let frame = model.frames[id] else { return }
        let others = model.nodeIDs.filter { $0 != id }.compactMap { model.frames[$0] }
        let covers = others.contains { other in
            let overlap = other.intersection(frame)
            guard !overlap.isNull else { return false }
            let smaller = min(other.width * other.height, frame.width * frame.height)
            return overlap.width * overlap.height > smaller * 0.25
        }
        guard covers else { return }
        let spot = nearestFree(frame, among: others)
        guard spot != frame else { return }
        setFrames([id: spot], animated: true, undoAction: nil)
    }

    /// The free place for `rect` closest to where it is.
    private func nearestFree(_ rect: CGRect, among others: [CGRect]) -> CGRect {
        let padded = others.map { $0.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2) }
        let step: CGFloat = 40
        var best: CGRect?
        var bestDistance = CGFloat.infinity
        for ring in 1...60 {
            // Rings are checked whole, so the nearest spot wins over the first one found.
            if best != nil, CGFloat(ring - 1) * step > bestDistance { break }
            for dy in -ring...ring {
                for dx in -ring...ring where max(abs(dx), abs(dy)) == ring {
                    let candidate = clamp(rect.offsetBy(dx: CGFloat(dx) * step, dy: CGFloat(dy) * step))
                    guard !padded.contains(where: { $0.intersects(candidate) }) else { continue }
                    let distance = hypot(candidate.minX - rect.minX, candidate.minY - rect.minY)
                    if distance < bestDistance { best = candidate; bestDistance = distance }
                }
            }
        }
        return best ?? freeSpot(size: rect.size, near: rect)
    }

    // MARK: Arranging

    /// Moves tiles, sliding them there when `animated`; undoable when `undoAction` is given.
    func setFrames(_ frames: [UUID: CGRect], animated: Bool, undoAction: String?) {
        let old = model.frames.filter { frames[$0.key] != nil }
        if let undoAction, let undoManager {
            undoManager.registerUndo(withTarget: self) { target in
                target.setFrames(old, animated: true, undoAction: undoAction)
            }
            undoManager.setActionName(undoAction)
        }
        model.animateNextLayout = animated
        var all = model.frames
        for (id, frame) in frames { all[id] = clamp(frame) }
        model.frames = all
        DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.35 : 0)) { [weak self] in self?.tileDidSettle() }
    }

    /// Puts each project's tiles together in a block, the blocks side by side (tiles not in a
    /// project last), where the board's tiles were. Sizes don't change.
    func arrangeByProject() {
        arrange(only: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in self?.fitAll() }
    }

    /// Arranges `only` those tiles (a group's), or every tile, by project.
    func arrange(only: Set<UUID>?) {
        // Another arrangement than the one the board was keeping.
        keepLayout(nil, undoable: true)
        let views = model.surfaces.filter { only?.contains($0.id) ?? true }
        let placed = views.compactMap { view in model.frames[view.id].map { (view.id, $0) } }
        guard let origin = placed.map(\.1).boundingRect?.origin else { return }
        // Groups in the order their projects got colors; within one, reading order.
        var byProject: [String: [(UUID, CGRect)]] = [:]
        for (id, frame) in placed { byProject[model.projects[id] ?? "", default: []].append((id, frame)) }
        let keys = byProject.keys.sorted { a, b in
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            return (model.colors[a] ?? .max, a) < (model.colors[b] ?? .max, b)
        }
        var frames: [UUID: CGRect] = [:]
        let groupGap = Self.gap * 4 + BoardGroupsView.labelHeight * 4
        var x = origin.x, y = origin.y + BoardGroupsView.labelHeight, rowHeight: CGFloat = 0
        let rowLimit: CGFloat = 4200
        for key in keys {
            let tiles = byProject[key, default: []].sorted { a, b in
                abs(a.1.minY - b.1.minY) > 60 ? a.1.minY < b.1.minY : a.1.minX < b.1.minX
            }
            let columns = tiles.count <= 3 ? tiles.count : Int(ceil(Double(tiles.count).squareRoot()))
            // Lay the block out at 0,0 first, to know its size.
            var block: [(UUID, CGRect)] = []
            var cx: CGFloat = 0, cy: CGFloat = 0, lineHeight: CGFloat = 0, width: CGFloat = 0
            for (index, tile) in tiles.enumerated() {
                if index > 0, index % columns == 0 {
                    cx = 0
                    cy += lineHeight + Self.gap
                    lineHeight = 0
                }
                block.append((tile.0, CGRect(x: cx, y: cy, width: tile.1.width, height: tile.1.height)))
                cx += tile.1.width + Self.gap
                width = max(width, cx - Self.gap)
                lineHeight = max(lineHeight, tile.1.height)
            }
            let height = cy + lineHeight
            if x > origin.x, x + width - origin.x > rowLimit {
                x = origin.x
                y += rowHeight + groupGap
                rowHeight = 0
            }
            for (id, rect) in block { frames[id] = rect.offsetBy(dx: x, dy: y) }
            x += width + groupGap
            rowHeight = max(rowHeight, height)
        }
        setFrames(frames, animated: true, undoAction: only == nil ? "Arrange by Project" : "Tidy Group")
    }

    /// The first place a tile of `size` fits without covering another, searching outward from
    /// the right of `anchor`, or from the middle of the view.
    func freeSpot(size: CGSize, near anchor: CGRect?, around point: CGPoint? = nil) -> CGRect {
        let start: CGPoint
        if let point {
            start = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        } else if let anchor {
            start = CGPoint(x: anchor.maxX + Self.gap, y: anchor.minY)
        } else {
            let view = canvas?.documentVisibleRect
                ?? CGRect(x: Self.boardSize.width / 2 - 600, y: Self.boardSize.height / 2 - 400, width: 1200, height: 800)
            start = CGPoint(x: view.midX - size.width / 2, y: view.midY - size.height / 2)
        }
        // Only tiles still on the board (closed ones keep their last frame for undo).
        let ids = Set(model.nodeIDs)
        let others = model.frames.filter { ids.contains($0.key) }.values.map { $0.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2) }
        // Half a tile at a time, so a free spot close by isn't stepped over.
        let stepX = (size.width + Self.gap) / 2, stepY = (size.height + Self.gap) / 2
        for ring in 0...32 {
            for dy in -ring...ring {
                for dx in -ring...ring where max(abs(dx), abs(dy)) == ring {
                    let rect = clamp(CGRect(x: start.x + CGFloat(dx) * stepX, y: start.y + CGFloat(dy) * stepY,
                                            width: size.width, height: size.height))
                    if !others.contains(where: { $0.intersects(rect) }) { return rect }
                }
            }
        }
        return clamp(CGRect(origin: start, size: size))
    }

    /// A free spot beside a tile of `project`, so a new tile joins its group, as close to
    /// `anchor` (or the group's middle) as there's room. Anywhere free when the project has no
    /// tiles yet or no room beside them.
    func freeSpot(size: CGSize, project: String?, near anchor: CGRect?) -> CGRect {
        let mates = model.surfaces.filter { project != nil && model.projects[$0.id] == project }.compactMap { model.frames[$0.id] }
        guard !mates.isEmpty else { return freeSpot(size: size, near: anchor) }
        let ids = Set(model.nodeIDs)
        let others = model.frames.filter { ids.contains($0.key) }.values.map { $0.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2) }
        let target = anchor ?? mates.dropFirst().reduce(mates[0]) { $0.union($1) }
        var best: (rect: CGRect, distance: CGFloat)?
        for mate in mates {
            // Right, below, left and above, lined up with the tile.
            let origins = [
                CGPoint(x: mate.maxX + Self.gap, y: mate.minY),
                CGPoint(x: mate.minX, y: mate.maxY + Self.gap),
                CGPoint(x: mate.minX - Self.gap - size.width, y: mate.minY),
                CGPoint(x: mate.minX, y: mate.minY - Self.gap - size.height),
            ]
            for origin in origins {
                let rect = clamp(CGRect(origin: origin, size: size))
                guard !others.contains(where: { $0.intersects(rect) }) else { continue }
                // Rows read better than columns: going down costs a little more.
                let distance = hypot(rect.midX - target.midX, (rect.midY - target.midY) * 1.3)
                if distance < best?.distance ?? .infinity { best = (rect, distance) }
            }
        }
        return best?.rect ?? freeSpot(size: size, near: anchor)
    }

    private func clamp(_ rect: CGRect) -> CGRect {
        var rect = rect
        rect.origin.x = min(max(rect.origin.x, 0), Self.boardSize.width - rect.width)
        rect.origin.y = min(max(rect.origin.y, 0), Self.boardSize.height - rect.height)
        return rect
    }
}
#endif

import CoreGraphics
import AppCoreShared
import ImageCore

/// Source-normalized geometry, with the same fit/zoom/pan convention as RepairArrowView.
/// ImageCore owns exact source/output projection; this helper adds viewer fit/zoom/pan
/// and pure editing operations without clipping stored geometry or off-image handles.
struct GradientMaskViewerGeometry {
    let mapping: ICGeometryMapping
    let viewerSize: CGSize
    let displayRect: CGRect
    let zoom: CGFloat
    let offset: CGPoint

    init?(mapping: ICGeometryMapping, viewerSize: CGSize, zoomLevel: Double, viewportRect: CGRect) {
        guard viewerSize.width.isFinite, viewerSize.height.isFinite,
              viewerSize.width > 0, viewerSize.height > 0, zoomLevel.isFinite, zoomLevel > 0,
              viewportRect.midX.isFinite, viewportRect.midY.isFinite else { return nil }
        self.mapping = mapping
        self.viewerSize = viewerSize
        zoom = CGFloat(zoomLevel)
        let scale = min(viewerSize.width / mapping.outputSize.width, viewerSize.height / mapping.outputSize.height)
        let fitted = CGSize(width: mapping.outputSize.width * scale, height: mapping.outputSize.height * scale)
        displayRect = CGRect(x: (viewerSize.width - fitted.width) / 2, y: (viewerSize.height - fitted.height) / 2,
                             width: fitted.width, height: fitted.height)
        offset = CGPoint(x: (0.5 - viewportRect.midX) * viewerSize.width * zoom,
                         y: (0.5 - viewportRect.midY) * viewerSize.height * zoom)
    }

    func viewerPoint(_ source: CGPoint) -> CGPoint? {
        guard let output = mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: source) else { return nil }
        let point = CGPoint(x: viewerSize.width / 2 + (displayRect.minX + output.x * displayRect.width - viewerSize.width / 2) * zoom + offset.x,
                            y: viewerSize.height / 2 + (displayRect.minY + output.y * displayRect.height - viewerSize.height / 2) * zoom + offset.y)
        return point.x.isFinite && point.y.isFinite ? point : nil
    }

    func sourcePoint(_ viewer: CGPoint, requireImageHit: Bool = false) -> CGPoint? {
        let base = CGPoint(x: viewerSize.width / 2 + (viewer.x - offset.x - viewerSize.width / 2) / zoom,
                           y: viewerSize.height / 2 + (viewer.y - offset.y - viewerSize.height / 2) / zoom)
        let output = CGPoint(x: (base.x - displayRect.minX) / displayRect.width,
                             y: (base.y - displayRect.minY) / displayRect.height)
        if requireImageHit {
            // Reject both fit margins and empty wedges introduced by rotation/keystone.
            return mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: output)
        }
        return mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output)
    }

    func pixels(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * mapping.sourceSize.width, y: point.y * mapping.sourceSize.height)
    }

    func normalized(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / mapping.sourceSize.width, y: point.y / mapping.sourceSize.height)
    }

    func snapped(_ point: CGPoint, about anchor: CGPoint) -> CGPoint {
        let a = pixels(anchor), p = pixels(point)
        let angle = (atan2(p.y - a.y, p.x - a.x) / (.pi / 4)).rounded() * (.pi / 4)
        let length = hypot(p.x - a.x, p.y - a.y)
        return normalized(CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length))
    }

    enum LinearHandle: Equatable { case start, middle, end }
    enum RadialHandle: Equatable { case center, left, right, top, bottom, rotation, feather }

    func linearHandle(at viewer: CGPoint, gradient: LinearGradientMask) -> LinearHandle? {
        let handles: [(LinearHandle, CGPoint)] = [(.middle, gradient.middle), (.start, gradient.start), (.end, gradient.end)]
        return nearestHandle(at: viewer, handles: handles)
    }

    func linearLine(through center: CGPoint, gradient: LinearGradientMask) -> [CGPoint] {
        let a = pixels(gradient.start), b = pixels(gradient.end), c = pixels(center)
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0.0001 else { return [] }
        let extent: CGFloat = 1
        let dx = -(b.y - a.y) / length * extent, dy = (b.x - a.x) / length * extent
        return [normalized(CGPoint(x: c.x - dx, y: c.y - dy)), normalized(CGPoint(x: c.x + dx, y: c.y + dy))]
    }

    func newLinear(from anchor: CGPoint, to point: CGPoint, centered: Bool, snap: Bool) -> LinearGradientMask {
        let end = snap ? snapped(point, about: anchor) : point
        let start = centered ? CGPoint(x: 2 * anchor.x - end.x, y: 2 * anchor.y - end.y) : anchor
        // Native orientation: start = 100%, middle = 50%, end = 0%.
        return LinearGradientMask(start: start, end: end)
    }

    func editLinear(_ initial: LinearGradientMask, handle: LinearHandle, from anchor: CGPoint,
                    to point: CGPoint, alternate: Bool, snap: Bool) -> LinearGradientMask {
        guard point != anchor else { return initial }
        var result = initial
        let delta = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
        if handle == .middle {
            result.start = CGPoint(x: initial.start.x + delta.x, y: initial.start.y + delta.y)
            result.end = CGPoint(x: initial.end.x + delta.x, y: initial.end.y + delta.y)
            result.middle = CGPoint(x: initial.middle.x + delta.x, y: initial.middle.y + delta.y)
            return result
        }
        // THE MEASURED BOUNDARY DRAG (Main feedMoveGradientStopLineOperation
        // 0x1013b85c4 / feedMoveGradientStartLineOperation 0x1013b8c3c): the
        // boundary slides ALONG THE GRADIENT AXIS by the drag's axis-projected
        // component (the native projects both raw drag points onto the
        // perpendicular line through the fixed boundary and takes the foot
        // difference), and the OPPOSITE BOUNDARY NEVER MOVES - there is no
        // mirror. The modifier semantics, measured on the current event's
        // po_shiftKeyDown / po_altKeyDown:
        // - default: the native weight is untouched, so the middle keeps its
        //   FRACTION and slides proportionally with the boundary;
        // - Option: the middle keeps its ABSOLUTE position (the weight
        //   re-derives as the distance fraction; the END-line operation clamps
        //   the weight below at 0, which lands the middle ON the moved END
        //   once the middle falls beyond it);
        // - Shift: the snap references the weighted middle (the exact native
        //   snap arithmetic is still open; the port keeps the 45-degree snap).
        let a = pixels(initial.start), b = pixels(initial.end)
        let dx = b.x - a.x, dy = b.y - a.y
        let squared = dx * dx + dy * dy
        guard squared > 0.000001 else { return initial }
        let from = pixels(anchor), to = pixels(point)
        let projected = ((to.x - from.x) * dx + (to.y - from.y) * dy) / squared
        let original = handle == .start ? a : b
        var moved = normalized(CGPoint(x: original.x + projected * dx, y: original.y + projected * dy))
        if snap { moved = snapped(moved, about: initial.middle) }
        if handle == .start { result.start = moved } else { result.end = moved }
        let middle = pixels(initial.middle)
        let fraction = ((middle.x - a.x) * dx + (middle.y - a.y) * dy) / squared
        if alternate {
            result.middle = initial.middle
            if handle == .end,
               hypot(middle.x - a.x, middle.y - a.y) > hypot(pixels(moved).x - a.x, pixels(moved).y - a.y) {
                result.middle = moved
            }
            result.isAsymmetrical = result.middle != CGPoint(x: (result.start.x + result.end.x) / 2,
                                                              y: (result.start.y + result.end.y) / 2)
        } else {
            result.middle = CGPoint(x: result.start.x + (result.end.x - result.start.x) * fraction,
                                    y: result.start.y + (result.end.y - result.start.y) * fraction)
            result.isAsymmetrical = initial.isAsymmetrical
        }
        return result
    }

    func radialPoint(_ gradient: RadialGradientMask, angle: CGFloat, factor: CGFloat = 1) -> CGPoint {
        let rotation = CGFloat(gradient.rotation * .pi / 180)
        let x = cos(angle) * gradient.radius.width * mapping.sourceSize.width / 2 * factor
        let y = sin(angle) * gradient.radius.height * mapping.sourceSize.height / 2 * factor
        let center = pixels(gradient.center)
        return normalized(CGPoint(x: center.x + x * cos(rotation) - y * sin(rotation),
                                  y: center.y + x * sin(rotation) + y * cos(rotation)))
    }

    func radialCurve(_ gradient: RadialGradientMask, factor: CGFloat = 1) -> [CGPoint] {
        (0...192).map { radialPoint(gradient, angle: CGFloat($0) / 192 * 2 * .pi, factor: factor) }
    }

    func radialHandles(_ gradient: RadialGradientMask) -> [(RadialHandle, CGPoint)] {
        let top = radialPoint(gradient, angle: -.pi / 2)
        let c = viewerPoint(gradient.center), t = viewerPoint(top)
        var handles: [(RadialHandle, CGPoint)] = [(.center, gradient.center),
            (.left, radialPoint(gradient, angle: .pi)), (.right, radialPoint(gradient, angle: 0)),
            (.top, top), (.bottom, radialPoint(gradient, angle: .pi / 2)),
            (.feather, radialPoint(gradient, angle: 0, factor: CGFloat(1 - gradient.feather)))]
        if let c, let t {
            let distance = hypot(t.x - c.x, t.y - c.y)
            if distance > 0.001, let rotation = sourcePoint(CGPoint(x: t.x + (t.x - c.x) / distance * 28,
                                                                   y: t.y + (t.y - c.y) / distance * 28)) {
                handles.append((.rotation, rotation))
            }
        }
        handles[5].1 = displacedFeatherHandle(gradient, handles: handles)
        return handles
    }

    func radialHandle(at viewer: CGPoint, gradient: RadialGradientMask) -> RadialHandle? {
        nearestHandle(at: viewer, handles: radialHandles(gradient))
    }

    private func displacedFeatherHandle(_ gradient: RadialGradientMask,
                                        handles: [(RadialHandle, CGPoint)]) -> CGPoint {
        let feather = handles[5].1
        guard let origin = viewerPoint(feather),
              handles.prefix(5).contains(where: {
                  guard let point = viewerPoint($0.1) else { return false }
                  return hypot(point.x - origin.x, point.y - origin.y) < 1
              }),
              let center = viewerPoint(gradient.center),
              let right = viewerPoint(radialPoint(gradient, angle: 0)) else { return feather }
        let dx = right.x - center.x, dy = right.y - center.y
        let length = hypot(dx, dy)
        let perpendicular = length > 0.001 ? CGPoint(x: -dy / length, y: dx / length) : CGPoint(x: 0, y: 1)
        let others = handles.filter { $0.0 != .feather }.compactMap { viewerPoint($0.1) }
        // Only the handle moves. Its source-space drag still measures displacement
        // from the captured pointer anchor, never from this visual offset.
        // TODO(original UI parity): verify the native coincident-handle affordance;
        // this offset keeps both controls accessible without altering mask geometry.
        for distance in stride(from: 24, through: 104, by: 16) {
            for sign in [CGFloat(1), -1] {
                let candidate = CGPoint(x: origin.x + perpendicular.x * CGFloat(distance) * sign,
                                        y: origin.y + perpendicular.y * CGFloat(distance) * sign)
                if others.allSatisfy({ hypot($0.x - candidate.x, $0.y - candidate.y) > 10 }),
                   let source = sourcePoint(candidate) { return source }
            }
        }
        return feather
    }

    func newRadial(from anchor: CGPoint, to point: CGPoint, centered: Bool, circle: Bool) -> RadialGradientMask {
        let a = pixels(anchor), p = pixels(point)
        var dx = p.x - a.x, dy = p.y - a.y
        if circle {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        let center = centered ? anchor : normalized(CGPoint(x: a.x + dx / 2, y: a.y + dy / 2))
        let multiplier: CGFloat = centered ? 2 : 1
        // feedCreateRadialOperation (0x1012f2b88) stores the native inner-edge
        // fraction 0.5 for a new mask (the 7th word 0x3f000000), so the port's
        // feather = 1 - 0.5. Option anchors the center at the drag start,
        // Shift squares the drag to its largest component.
        return RadialGradientMask(center: center,
            radius: CGSize(width: abs(dx) * multiplier / mapping.sourceSize.width,
                           height: abs(dy) * multiplier / mapping.sourceSize.height), rotation: 0, feather: 0.5)
    }

    func editRadial(_ initial: RadialGradientMask, handle: RadialHandle, from anchor: CGPoint,
                    to point: CGPoint, alternate: Bool, snap: Bool) -> RadialGradientMask {
        guard point != anchor else { return initial }
        var result = initial
        // THE MEASURED PAN (feedPanRadialOperation 0x1012f2e80): the center
        // translates by the drag's total delta; the native reads no modifier.
        if handle == .center {
            result.center = CGPoint(x: initial.center.x + point.x - anchor.x, y: initial.center.y + point.y - anchor.y)
            return result
        }
        let c = pixels(initial.center), a = pixels(anchor), p = pixels(point)
        // THE MEASURED ROTATION (feedRotateRadialOperation 0x1012f3558): the
        // pointer's angular sweep about the center adds to the rotation of
        // both half-axis vectors; the native reads NO modifier here - the
        // old 45-degree snap was invented and is gone.
        if handle == .rotation {
            let sweep = atan2(p.y - c.y, p.x - c.x) - atan2(a.y - c.y, a.x - c.x)
            result.rotation = initial.rotation + Double(sweep * 180 / .pi)
            return result
        }
        // THE MEASURED RATIO LAW (distanceRatioChangeFromAnchorPoint:
        // betweenPoint0:point1: 0x1012f50c4): every remaining operation scales
        // from the drag's DISTANCE RATIO about an anchor point in source
        // pixels, r = |to - anchor| / |from - anchor|, negated when the drag
        // ray swings past 90 degrees around the anchor, and 1 when the drag
        // starts on the anchor itself.
        let rotation = CGFloat(initial.rotation * .pi / 180)
        let halfWidth = initial.radius.width * mapping.sourceSize.width / 2
        let halfHeight = initial.radius.height * mapping.sourceSize.height / 2
        let u = CGPoint(x: halfWidth * cos(rotation), y: halfWidth * sin(rotation))
        let v = CGPoint(x: -halfHeight * sin(rotation), y: halfHeight * cos(rotation))
        // The native's 7th parameter is the inner-edge fraction (1 - feather).
        let inner = CGFloat(1 - initial.feather)
        let offset: CGPoint
        switch handle {
        case .left: offset = CGPoint(x: -u.x, y: -u.y)
        case .right: offset = u
        case .top: offset = CGPoint(x: -v.x, y: -v.y)
        case .bottom: offset = v
        default: offset = .zero
        }
        // Option on the anchor resize (feedResizeMaskOperation 0x1012f2f58):
        // the ratio anchor slides toward the dragged anchor by
        // (0.5 + inner / 2) of its offset, and the center afterwards
        // re-derives from the signed ratio.
        let ratioAnchor = alternate && offset != .zero
            ? CGPoint(x: c.x + offset.x * (0.5 + inner / 2), y: c.y + offset.y * (0.5 + inner / 2))
            : c
        let start = CGPoint(x: a.x - ratioAnchor.x, y: a.y - ratioAnchor.y)
        let end = CGPoint(x: p.x - ratioAnchor.x, y: p.y - ratioAnchor.y)
        let startDistance = hypot(start.x, start.y)
        var ratio = startDistance > 0 ? hypot(end.x, end.y) / startDistance : 1
        var sweep = atan2(end.y, end.x) - atan2(start.y, start.x)
        sweep = sweep.truncatingRemainder(dividingBy: 2 * .pi)
        if sweep > .pi { sweep -= 2 * .pi }
        if sweep <= -.pi { sweep += 2 * .pi }
        if abs(sweep) > .pi / 2 { ratio = -ratio }
        let magnitude = abs(ratio)
        if handle == .left || handle == .right || handle == .top || handle == .bottom {
            // The dragged anchor's own half axis always scales by the ratio;
            // Shift scales the other axis by the same ratio.
            var newU = u, newV = v
            if handle == .left || handle == .right {
                newU = CGPoint(x: u.x * ratio, y: u.y * ratio)
                if snap { newV = CGPoint(x: v.x * ratio, y: v.y * ratio) }
            } else {
                newV = CGPoint(x: v.x * ratio, y: v.y * ratio)
                if snap { newU = CGPoint(x: u.x * ratio, y: u.y * ratio) }
            }
            if alternate {
                result.center = normalized(CGPoint(x: c.x + (c.x - ratioAnchor.x) * (ratio - 1),
                                                    y: c.y + (c.y - ratioAnchor.y) * (ratio - 1)))
            }
            result.radius = CGSize(width: max(0.000001, hypot(newU.x, newU.y) * 2 / mapping.sourceSize.width),
                                   height: max(0.000001, hypot(newV.x, newV.y) * 2 / mapping.sourceSize.height))
        } else if handle == .feather {
            // THE MEASURED INNER EDGE (feedResizeInnerEdgeOperation
            // 0x1012f31c4): the inner fraction scales by the ratio
            // (inner' = |ratio| * inner); pushing it past the outer edge
            // swaps the two ellipses and INVERTS the mask, and Shift resizes
            // about the feather band's midpoint (inner + 1) / 2 instead.
            // The native also offers an outer-edge drag
            // (feedResizeOuterEdgeOperation 0x1012f3388, inner' = inner /
            // |ratio| with the same crossover) for the ring between the four
            // anchors; the port's overlay has no ring hit region, so that
            // operation stays unported.
            let dragged = magnitude * inner
            if snap {
                if dragged <= (inner + 1) / 2 {
                    let scale = inner * (1 - magnitude) + 1
                    result.radius = CGSize(width: max(0.000001, initial.radius.width * scale),
                                           height: max(0.000001, initial.radius.height * scale))
                    result.feather = 1 - Double(dragged / scale)
                } else {
                    result.isInverted = !initial.isInverted
                    result.radius = CGSize(width: max(0.000001, initial.radius.width * dragged),
                                           height: max(0.000001, initial.radius.height * dragged))
                    result.feather = 1 - Double(max(0, (inner * (1 - magnitude) + 1) / dragged))
                }
            } else if dragged <= 1 {
                result.feather = 1 - Double(dragged)
            } else {
                result.isInverted = !initial.isInverted
                result.radius = CGSize(width: max(0.000001, initial.radius.width * dragged),
                                       height: max(0.000001, initial.radius.height * dragged))
                result.feather = 1 - Double(1 / dragged)
            }
        }
        return result
    }

    private func nearestHandle<Handle>(at viewer: CGPoint, handles: [(Handle, CGPoint)]) -> Handle? {
        // THE MEASURED HIT TOLERANCE: the linear layer tests its handle lines
        // with _hitTestLine's 10-point minimum distance (co-appcore 0x7995c)
        // and the radial layer draws 10x10-point anchor ovals tested with
        // pointIsNearTheEdge:distance: at 5 (an effective 10-point radius).
        var nearest: Handle?
        var nearestDistance: CGFloat = .infinity
        for (handle, source) in handles {
            guard let point = viewerPoint(source) else { continue }
            let distance = hypot(viewer.x - point.x, viewer.y - point.y)
            if distance <= 10, distance < nearestDistance {
                nearest = handle
                nearestDistance = distance
            }
        }
        return nearest
    }
}

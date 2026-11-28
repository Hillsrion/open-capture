import Foundation

/// A copy-returning mode-1 placement, for the Viewer only. It holds no
/// editable archive, fitting cache or path that can be published to a layer.
package struct NativeRepairSourcePreview {
    let maskID: UUID
    let repair: NativeRepairRenderInput
    let priorities: [Float]
}

extension NativeMaskAsset {
    package func mode1SourcePlacement(index: Int, source: NativeCoverArrow.Point) -> [NativeCoverArrow]? {
        // This asset has already validated its drawing, Vecs and zone map.
        // Keep pointer movement out of the archive writer and its tile scan.
        guard nativeRepair?.isRenderable == true, let original = coverMetadata?.arrows,
              original.indices.contains(index), source.x.isFinite, source.y.isFinite else { return nil }
        let arrow = original[index]
        return NativeCoverArrow.placing(index, in: original, source: source,
            destination: .init(xBits: arrow.destinationXBits, yBits: arrow.destinationYBits), mode: .mode1)
    }

    package func mode1DestinationPlacement(index: Int, destination: NativeCoverArrow.Point) -> [NativeCoverArrow]? {
        // Same in-memory mode-1 fast path for the destination handle: the
        // measured placement forwards the existing source bits.
        guard nativeRepair?.isRenderable == true, let original = coverMetadata?.arrows,
              original.indices.contains(index), destination.x.isFinite, destination.y.isFinite else { return nil }
        let arrow = original[index]
        return NativeCoverArrow.placing(index, in: original,
            source: .init(xBits: arrow.sourceXBits, yBits: arrow.sourceYBits),
            destination: destination, mode: .mode1)
    }

    package func sourcePreview(arrows: [NativeCoverArrow], selected: Int) -> NativeRepairSourcePreview? {
        guard let original = coverMetadata?.arrows, let nativeRepair,
              original.count == arrows.count, arrows.indices.contains(selected), arrows != original
        else { return nil }
        for i in original.indices {
            let old = original[i], new = arrows[i]
            let expected = old.placementOptions(selected: i == selected, mode: .mode1)
            guard old.rawType == new.rawType, old.destinationXBits == new.destinationXBits,
                  old.destinationYBits == new.destinationYBits, expected == new.options,
                  i == selected || (old.sourceXBits == new.sourceXBits && old.sourceYBits == new.sourceYBits)
            else { return nil }
        }
        let moved = arrows[selected]
        let point = NativeCoverArrow.Point(xBits: moved.sourceXBits, yBits: moved.sourceYBits)
        if let zoned = nativeRepair.zoned {
            guard let placed = zoned.placingSource(point, at: selected), let active = placed.arrows[selected] else { return nil }
            // All other Vecs carry bit 4 in this verified mode-1 path.
            // Compare padded destination boxes to the translated source ROI,
            // not the clipped readback rects or the individual arrow points.
            let priorities = placed.map.boxes.enumerated().map { i, box in
                i == selected || box == .zero ? 0 : NativeRepairDragPriority.factor(
                    destination: box, activeDestination: placed.map.boxes[selected], dx: active.dx, dy: active.dy)
            }
            return .init(maskID: id, repair: zoned.kind == .heal ? .zonedHeal(placed) : .zonedClone(placed),
                         priorities: priorities)
        }
        guard let single = nativeRepair.single?.placingSource(point) else { return nil }
        return .init(maskID: id, repair: single.kind == .heal ? .heal(single) : .clone(single), priorities: [])
    }

    package func destinationPreview(arrows: [NativeCoverArrow], selected: Int) -> NativeRepairSourcePreview? {
        // Mirrors sourcePreview with the roles swapped: only the selected
        // Vec's destination may differ; every source stays bit-exact.
        guard let original = coverMetadata?.arrows, let nativeRepair,
              original.count == arrows.count, arrows.indices.contains(selected), arrows != original
        else { return nil }
        for i in original.indices {
            let old = original[i], new = arrows[i]
            let expected = old.placementOptions(selected: i == selected, mode: .mode1)
            guard old.rawType == new.rawType, old.sourceXBits == new.sourceXBits,
                  old.sourceYBits == new.sourceYBits, expected == new.options,
                  i == selected || (old.destinationXBits == new.destinationXBits
                      && old.destinationYBits == new.destinationYBits)
            else { return nil }
        }
        let moved = arrows[selected]
        let point = NativeCoverArrow.Point(xBits: moved.destinationXBits, yBits: moved.destinationYBits)
        if let zoned = nativeRepair.zoned {
            guard let placed = zoned.placingDestination(point, at: selected),
                  let active = placed.arrows[selected] else { return nil }
            let priorities = placed.map.boxes.enumerated().map { i, box in
                i == selected || box == .zero ? 0 : NativeRepairDragPriority.factor(
                    destination: box, activeDestination: placed.map.boxes[selected], dx: active.dx, dy: active.dy)
            }
            return .init(maskID: id, repair: zoned.kind == .heal ? .zonedHeal(placed) : .zonedClone(placed),
                         priorities: priorities)
        }
        guard let single = nativeRepair.single?.placingDestination(point) else { return nil }
        return .init(maskID: id, repair: single.kind == .heal ? .heal(single) : .clone(single), priorities: [])
    }
}

enum NativeRepairDragPriority {
    static func factor(destination a: SIMD4<Int32>, activeDestination b: SIMD4<Int32>,
                       dx: Int32, dy: Int32) -> Float {
        // CloneBlend::SetParameters (0x1393ef0..0x1393fc8). At scale 1
        // CoverGetSourceROIs moves the selected box by its rounded shift
        // without clipping, even when pixels will later be read reflected.
        func axis(_ i: Int, _ shift: Int32) -> Float {
            let sizeA = Int(a[i + 1]) - Int(a[i]), sizeB = Int(b[i + 1]) - Int(b[i])
            let centerA = Float(2 * Int(a[i]) + sizeA) * 0.5
            let centerB = Float(2 * (Int(b[i]) + Int(shift)) + sizeB) * 0.5
            let limit = Float(sizeA + sizeB) + 1
            let t = min(max((2 * abs(centerA - centerB) - limit) / (Float(max(sizeA, sizeB)) - limit), 0), 1)
            return (t * t) * (3 - 2 * t)
        }
        return min(axis(0, dx), axis(2, dy))
    }
}

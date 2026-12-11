import CoreGraphics
import CoreImage
import Foundation

/// Dispatches supported Cover operations on the unscaled RAW grid.
final class NativeCoverRenderOperation: ImageOperation {
    func execute(input: CIImage, settings: IC_ProcessSettings,
                 parameters: SImageOperationAllParameters) -> CIImage {
        guard let analysisSource = parameters.nativeRepairSource else { return input }
        return Self.apply(input: input, repairs: settings.nativeRepairLayers,
                          analysisSource: analysisSource) ?? input
    }

    /// Applies the layers in original order against one shared output. Each
    /// layer samples the immutable `analysisSource` and blends into the
    /// accumulated `input`, matching the original CloneBlend layer loop. A
    /// transient source-placement preview substitutes only its owned layer;
    /// every other layer keeps its persisted input.
    static func apply(input: CIImage,
                      repairs: [(input: NativeRepairRenderInput, opacity: Float, owner: UUID?)],
                      analysisSource: CIImage,
                      preview: (id: UUID, repair: NativeRepairRenderInput, priorities: [Float])? = nil,
                      usesCameraRGB: Bool = false) -> CIImage? {
        guard !repairs.isEmpty else { return nil }
        var current = input
        for layer in repairs {
            let repair: NativeRepairRenderInput
            let priorities: [Float]?
            if let preview, preview.id == layer.owner {
                repair = preview.repair
                priorities = preview.priorities
            } else {
                repair = layer.input
                priorities = nil
            }
            guard let image = Self.apply(input: current, repair: repair, opacity: layer.opacity,
                                         analysisSource: analysisSource, previewPriorities: priorities,
                                         usesCameraRGB: usesCameraRGB),
                  image.extent == current.extent else { return nil }
            current = image
        }
        return current
    }

    static func apply(input: CIImage, repair: NativeRepairRenderInput, opacity: Float, analysisSource: CIImage,
                      previewPriorities: [Float]? = nil, usesCameraRGB: Bool = false) -> CIImage? {
        if let zoned = repair.zoned {
            return NativeZonedRepairRenderOperation.apply(input: input, repair: zoned, opacity: opacity,
                analysisSource: analysisSource, previewPriorities: previewPriorities, usesCameraRGB: usesCameraRGB)
        }
        guard let single = repair.single else { return nil }
        return NativeSingleRepairRenderOperation.apply(input: input, repair: single, opacity: opacity,
            analysisSource: analysisSource, unanalysedPreview: previewPriorities != nil, usesCameraRGB: usesCameraRGB)
    }
}

enum NativeSingleRepairRenderOperation {
    static func apply(input: CIImage, repair: NativeSingleRepairInput, opacity: Float,
                      analysisSource: CIImage? = nil, unanalysedPreview: Bool = false,
                      usesCameraRGB: Bool = false) -> CIImage? {
        let imageWidth = repair.raster.width, imageHeight = repair.raster.height
        let extent = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        guard input.extent == extent, opacity.isFinite, (0...1).contains(opacity) else { return nil }
        guard opacity > 0, repair.shiftX != 0 || repair.shiftY != 0 else { return input }
        // The original CloneBlend reads the shifted source from the immutable
        // base, not from the layer-modified output. Without an explicit base
        // the caller is a single-layer test where input is the base.
        let sourceBase = analysisSource ?? input
        guard sourceBase.extent == extent else { return nil }

        let box = repair.coveredPixels
        let gain: NativeHealGainGrid?
        if let zone = repair.zone, !unanalysedPreview {
            let zoneBox = zone.bounds
            let tileBounds = box.expandingToDrawingTiles(width: imageWidth, height: imageHeight)
            guard let intersection = tileBounds.intersecting(.init(left: zoneBox.x, top: zoneBox.y,
                width: zoneBox.width, height: zoneBox.height)) else { return input }
            let bounds = NativeHealGainAnalysis.Bounds(x: intersection.left, y: intersection.top,
                width: intersection.width, height: intersection.height)
            // Saved Cover/Data survives persistence, but can be stale for
            // this source. Always fit against the verified neutral RAW.
            guard let analysisSource,
                  let prepared = NativeHealAnalysisPreparation.analyze(image: analysisSource, drawing: repair.raster,
                      zone: zone, bounds: bounds, source: repair.source, destination: repair.destination)
            else { return nil }
            gain = prepared.gain
        } else {
            gain = nil
        }
        let regions = box.area <= NativeRepairReadback.maximumPatchPixels
            ? [box] : box.occupiedRegions(in: repair.raster, side: 256)
        var result = input
        for region in regions {
            guard let patch = renderPatch(input: input, sourceBase: sourceBase, repair: repair, box: region,
                opacity: opacity, gain: gain, usesCameraRGB: usesCameraRGB) else { return nil }
            result = patch.composited(over: result)
        }
        return result.cropped(to: extent)
    }

    private static func renderPatch(input: CIImage, sourceBase: CIImage, repair: NativeSingleRepairInput,
                                    box: NativeRepairReadback.RawRect, opacity: Float, gain: NativeHealGainGrid?,
                                    usesCameraRGB: Bool) -> CIImage? {
        let imageWidth = repair.raster.width, imageHeight = repair.raster.height
        let width = box.width, height = box.height
        let sourceX = (box.left..<box.right).map {
            NativeSimpleClone.reflected(Int32($0) &+ repair.shiftX, limit: imageWidth - 1)
        }
        let sourceY = (box.top..<box.bottom).map {
            NativeSimpleClone.reflected(Int32($0) &+ repair.shiftY, limit: imageHeight - 1)
        }
        guard let srcLeft = sourceX.min(), let srcRight = sourceX.max(),
              let srcTop = sourceY.min(), let srcBottom = sourceY.max() else { return nil }
        let srcWidth = srcRight - srcLeft + 1
        let sourceRect = NativeRepairReadback.RawRect(left: srcLeft, top: srcTop, width: srcWidth,
                                                     height: srcBottom - srcTop + 1)
        guard let immutableSource = NativeRepairReadback.read(sourceBase, rawRect: sourceRect, width: imageWidth, height: imageHeight),
              var destination = NativeRepairReadback.read(input, rawRect: box, width: imageWidth, height: imageHeight)
        else { return nil }
        let opacityPerByte = opacity / 255
        for row in 0..<height {
            let y = box.top + row
            let maskRow = y * imageWidth + box.left
            let dstRow = row * width * 4
            let srcRow = (sourceY[row] - srcTop) * srcWidth * 4
            for column in 0..<width {
                let coverage = repair.raster.pixels[maskRow + column]
                guard coverage != 0 else { continue }
                let from = srcRow + (sourceX[column] - srcLeft) * 4, to = dstRow + column * 4
                let alpha = opacityPerByte * Float(coverage), remaining = Float(1) - alpha
                if let zone = repair.zone {
                    let x = box.left + column
                    let correction = gain?.gain(atRawPixel: .init(Float(x), Float(y))) ?? .init(repeating: 1)
                    let mix: Float?
                    if zone.isFastInterior(x: x, y: y) { mix = nil }
                    else { mix = zone.renderWeight(x: x, y: y) }
                    if mix == 0 { continue }
                    for channel in 0..<3 {
                        let previous = destination[to + channel]
                        let corrected = immutableSource[from + channel] * correction[channel]
                        let fill = mix.map { NativeRepairSimpleZone.average(source: corrected, background: previous, repairWeight: $0) }
                            ?? corrected
                        destination[to + channel] = previous * remaining + fill * alpha
                    }
                } else {
                    for channel in 0..<3 {
                        destination[to + channel] = destination[to + channel] * remaining + immutableSource[from + channel] * alpha
                    }
                }
            }
        }
        let destinationRect = box.bitmapRect(rawHeight: imageHeight)
        let bytes = destination.withUnsafeBytes { Data($0) }
        return CIImage(bitmapData: bytes, bytesPerRow: width * 16, size: destinationRect.size,
                            format: .RGBAf, colorSpace: usesCameraRGB ? nil : NativeRepairReadback.colorSpace).transformed(by: .init(
                                translationX: destinationRect.minX, y: destinationRect.minY))
    }
}

import CoreGraphics
import CoreImage
import Foundation

/// Composites a supported Cover on the unscaled RAW grid before geometry.
final class NativeSingleRepairRenderOperation: ImageOperation {
    func execute(input: CIImage, settings: IC_ProcessSettings,
                 parameters: SImageOperationAllParameters) -> CIImage {
        guard let analysisSource = parameters.nativeRepairSource, let repair = settings.simpleNativeRepair else { return input }
        return Self.apply(input: input, repair: repair.input, opacity: repair.opacity,
                          analysisSource: analysisSource) ?? input
    }

    static func apply(input: CIImage, repair: NativeSingleRepairInput, opacity: Float,
                      analysisSource: CIImage? = nil) -> CIImage? {
        let imageWidth = repair.raster.width, imageHeight = repair.raster.height
        let extent = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        guard input.extent == extent, opacity.isFinite, (0...1).contains(opacity) else { return nil }
        guard opacity > 0, repair.shiftX != 0 || repair.shiftY != 0 else { return input }

        let box = repair.coveredPixels
        let gain: NativeHealGainGrid?
        if let zone = repair.zone {
            let zoneBox = zone.bounds
            let x = max(box.left, zoneBox.x), y = max(box.top, zoneBox.y)
            let width = min(box.right, zoneBox.x + zoneBox.width) - x
            let height = min(box.bottom, zoneBox.y + zoneBox.height) - y
            guard width > 0, height > 0 else { return input }
            let bounds = NativeHealGainAnalysis.Bounds(x: x, y: y, width: width, height: height)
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
        guard let immutableSource = NativeRepairReadback.read(input, rawRect: sourceRect, width: imageWidth, height: imageHeight),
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
        let patch = CIImage(bitmapData: bytes, bytesPerRow: width * 16, size: destinationRect.size,
                            format: .RGBAf, colorSpace: NativeRepairReadback.colorSpace).transformed(by: .init(
                                translationX: destinationRect.minX, y: destinationRect.minY))
        return patch.composited(over: input).cropped(to: extent)
    }
}

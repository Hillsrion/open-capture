import Foundation
import CoreGraphics
import CoreImage
import Vision

/// Reconstructed Keystone and Perspective Correction logic (AI-003).
/// Based on _IC_KeystoneStraighten and _ICP_GetAutoKeystoneLines.

public struct IC_AutoKeystoneLines {
    public var vertical: [IC_Line]
    public var horizontal: [IC_Line]
    
    public init() {
        self.vertical = []
        self.horizontal = []
    }
}

public struct IC_Line {
    public var start: CGPoint
    public var end: CGPoint
    public var confidence: Double
    
    public init(start: CGPoint, end: CGPoint, confidence: Double = 1.0) {
        self.start = start
        self.end = end
        self.confidence = confidence
    }
}

public class KeystoneEngine {
    
    /// Detects the strongest architectural rectangle and exposes its four guides.
    public static func detectGuidelines(in image: CIImage) -> IC_AutoKeystoneLines {
        guard let cgImage = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(
            image,
            from: image.extent
        ) else { return IC_AutoKeystoneLines() }
        return detectGuidelines(in: cgImage)
    }

    public static func detectGuidelines(in cgImage: CGImage) -> IC_AutoKeystoneLines {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumConfidence = 0.35
        request.minimumAspectRatio = 0.1
        request.quadratureTolerance = 35
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let rectangle = request.results?.max(by: { $0.confidence < $1.confidence }) else {
            return IC_AutoKeystoneLines()
        }

        func viewerPoint(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x, y: 1 - point.y)
        }
        let topLeft = viewerPoint(rectangle.topLeft)
        let topRight = viewerPoint(rectangle.topRight)
        let bottomLeft = viewerPoint(rectangle.bottomLeft)
        let bottomRight = viewerPoint(rectangle.bottomRight)
        let confidence = Double(rectangle.confidence)
        var lines = IC_AutoKeystoneLines()
        lines.vertical = [
            IC_Line(start: topLeft, end: bottomLeft, confidence: confidence),
            IC_Line(start: topRight, end: bottomRight, confidence: confidence)
        ]
        lines.horizontal = [
            IC_Line(start: topLeft, end: topRight, confidence: confidence),
            IC_Line(start: bottomLeft, end: bottomRight, confidence: confidence)
        ]
        // Measured BLOCKED(original parity): the native line extraction is
        // ICP_GetAutoKeystoneLines 0x11c90e4 (compiled), feeding the measured
        // IC_KeystoneGet 0x11d36e0 / IC_KeystoneSet 0x11d3780 / Straighten
        // 0x11d344c family; the Hough/RANSAC candidate combination lives inside
        // that compiled kernel, so Vision's strongest rectangle stays the
        // real-data fallback.
        return lines
    }
    
    /// Reconstructed Keystone Transformation (ENG-002).
    /// Based on _IC_KeystoneSet and _IC_KeystoneStraighten.
    public static func calculateTransform(from lines: IC_AutoKeystoneLines, settings: inout IC_ProcessSettings) {
        if !lines.vertical.isEmpty {
            let angles = lines.vertical.map {
                atan2($0.end.x - $0.start.x, $0.end.y - $0.start.y)
            }
            settings.geometry.keystoneTiltX = Float(
                pairedConvergence(angles) * 180 / .pi
            )
        }

        if !lines.horizontal.isEmpty {
            let angles = lines.horizontal.map {
                atan2($0.end.y - $0.start.y, $0.end.x - $0.start.x)
            }
            settings.geometry.keystoneTiltY = Float(
                pairedConvergence(angles) * 180 / .pi
            )
        }

        if !lines.vertical.isEmpty || !lines.horizontal.isEmpty {
            settings.geometry.keystoneAmount = 100.0
        }
    }

    private static func pairedConvergence(_ angles: [CGFloat]) -> CGFloat {
        guard let first = angles.first else { return 0 }
        guard angles.count > 1 else { return first }
        return (first - angles[1]) * 0.5
    }
}

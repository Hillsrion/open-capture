import SwiftUI
import AppCoreShared
import ImageCore

/// Reconstructed high-fidelity Annotations overlay (UI-007).
/// Stroke points live in source-normalized space and map through the shared
/// geometry (the same source/output contract RepairArrowView applies), so
/// annotations track crop, rotation and keystone changes.
public struct AnnotationsOverlayView: View {
    @ObservedObject var annotations: MCAnnotations
    /// The image's source/output geometry; nil keeps legacy view-pixel strokes.
    var mapping: ICGeometryMapping? = nil
    @ObservedObject var commands = AppCommandCenter.shared
    @ObservedObject var controller = COAnnotationController.shared
    @State private var currentLine: MCAnnotationsLine?

    /// Converts a canvas pixel location into source-normalized stroke storage.
    static func storedPoint(from location: CGPoint, canvas size: CGSize,
                            mapping: ICGeometryMapping?) -> CGPoint {
        guard let mapping, size.width > 0, size.height > 0 else { return location }
        let normalized = CGPoint(x: location.x / size.width, y: location.y / size.height)
        return mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: normalized) ?? location
    }

    /// Converts a source-normalized stroke point back to canvas pixels.
    static func displayedPoint(from stored: CGPoint, canvas size: CGSize,
                               mapping: ICGeometryMapping?) -> CGPoint {
        guard let mapping,
              let output = mapping.outputNormalizedPoint(fromSourceNormalizedPoint: stored) else {
            return stored
        }
        return CGPoint(x: output.x * size.width, y: output.y * size.height)
    }
    
    private var activeTool: AnnotationTool {
        if commands.selectedCursorToolID == "Annotate" { return .pen }
        if commands.selectedCursorToolID == "EraseAnnotation" { return .eraser }
        return .pen // Default
    }
    
    public enum AnnotationTool {
        case pen, eraser, note
    }
    
    public var body: some View {
        ZStack {
            // 1. Drawing Canvas
            GeometryReader { proxy in
                let size = proxy.size
                Canvas { context, _ in
                    for line in annotations.lines {
                        var path = Path()
                        if let first = line.points.first {
                            path.move(to: Self.displayedPoint(from: first, canvas: size, mapping: mapping))
                            for point in line.points.dropFirst() {
                                path.addLine(to: Self.displayedPoint(from: point, canvas: size, mapping: mapping))
                            }
                        }
                        context.stroke(path, with: .color(Color(hex: line.colorHex)), lineWidth: line.width)
                    }

                    if let line = currentLine {
                        var path = Path()
                        if let first = line.points.first {
                            path.move(to: Self.displayedPoint(from: first, canvas: size, mapping: mapping))
                            for point in line.points.dropFirst() {
                                path.addLine(to: Self.displayedPoint(from: point, canvas: size, mapping: mapping))
                            }
                        }
                        context.stroke(path, with: .color(Color(hex: line.colorHex)), lineWidth: line.width)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let tool = commands.selectedCursorToolID
                            if tool == "Annotate" {
                                if currentLine == nil {
                                    currentLine = MCAnnotationsLine(
                                        points: [Self.storedPoint(from: gesture.location, canvas: size, mapping: mapping)],
                                        colorHex: controller.currentColorHex,
                                        width: controller.brushSize
                                    )
                                } else {
                                    currentLine?.points.append(
                                        Self.storedPoint(from: gesture.location, canvas: size, mapping: mapping)
                                    )
                                }
                            } else if tool == "EraseAnnotation" {
                                // Logic: Remove line if point is near any stroke.
                                let eraserSize = controller.eraserSize
                                annotations.lines.removeAll { line in
                                    line.points.contains { pt in
                                        let display = Self.displayedPoint(from: pt, canvas: size, mapping: mapping)
                                        return abs(display.x - gesture.location.x) < eraserSize / 2
                                            && abs(display.y - gesture.location.y) < eraserSize / 2
                                    }
                                }
                            }
                        }
                        .onEnded { _ in
                            if let line = currentLine {
                                annotations.lines.append(line)
                                currentLine = nil
                            }
                        }
                )
            }
            
            // 2. Notes Layer
            ForEach($annotations.notes) { $note in
                TextField("Note...", text: $note.text)
                    .font(.system(size: 12))
                    .padding(4)
                    .background(Color.yellow.opacity(0.8))
                    .cornerRadius(4)
                    .foregroundColor(.black)
                    .position(note.position)
                    .frame(width: 150)
            }
        }
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // RGBA (32-bit)
            (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (1, 1, 1, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

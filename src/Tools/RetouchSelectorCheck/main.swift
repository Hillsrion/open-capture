import AppKit
import DataCore
import ImageCore
import ImageIO
import SwiftUI
import Vision

@testable import AppCoreShared
@testable import CaptureOneUI

/// Uses a private window, a disposable workspace and fresh document copies.
/// The fixture names and measured pose are documented in docs/portrait_selection.md.
@main struct RetouchSelectorCheck {
    struct CheckFailed: Error {
        let condition: String
        let line: Int
        init(_ condition: String, line: Int = #line) {
            self.condition = condition
            self.line = line
        }
    }
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        if args.count >= 4, args[1] == "--detector" {
            try compareDetector(Array(args.dropFirst(3)), reference: args[2])
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let fm = FileManager.default
        guard (2...3).contains(args.count) else { throw CheckFailed("Expected a directory of CR3 copies") }
        let d = URL(fileURLWithPath: CommandLine.arguments[1])
        let test = fm.temporaryDirectory.appendingPathComponent("OpenC1-ID50-" + UUID().uuidString)
        let root = test.appendingPathComponent("Capture")
        let state = test.appendingPathComponent("Workspace")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: test) }
        COWorkspaceManager.persistenceDirectoryOverride = state
        let manager = COWorkspaceManager.shared
        manager.activeWorkspace = try DefaultWorkspacePresetLoader().makeWorkspace(
            windowKind: .session, name: "Copy")

        setbuf(stdout, nil)
        let context = ObjectContext()
        let controller = AdjustmentToolController()
        let panel = VStack(spacing: 2) {
            RetouchSelectorToolView(controller: controller)
            RetouchFaceSkinToolView(controller: controller)
            RetouchTeethToolView(controller: controller)
            RetouchEyesToolView(controller: controller)
            Spacer()
        }.background(Color(white: 0.15))
        let host = NSHostingView(rootView: panel.frame(width: 280, height: 800))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 800), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        func tick() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
        tick()
        window.setContentSize(host.fittingSize)
        tick()
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.alphaValue = 1
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.displayIfNeeded()
        tick()
        let h = host.bounds.height
        print("host", host.bounds, "flipped", host.isFlipped)
        func click(_ x: CGFloat, _ y: CGFloat) {
            let pt = host.convert(NSPoint(x: x, y: host.isFlipped ? y : h - y), to: nil)
            for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                let ev = NSEvent.mouseEvent(
                    with: t, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if t == .leftMouseUp { app.postEvent(ev, atStart: true) } else { window.sendEvent(ev) }
            }
            tick()
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp, location: pt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0)!
            window.sendEvent(up)
            tick()
        }

        func snap(_ name: String, _ width: CGFloat) throws {
            let rect = CGRect(x: 0, y: host.isFlipped ? 0 : h - 500, width: width, height: 500)
            let bitmap = host.bitmapImageRepForCachingDisplay(in: rect)!
            host.cacheDisplay(in: rect, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: test.appendingPathComponent(name + ".png"))
        }

        let queue = BatchQueue()
        let renderer = CIContext()
        // Match ExportFileWriter's working space and precision for the
        // full-size readback. The PNG comparison uses decoded sRGB.
        let developmentRenderer = CIContext(options: [
            .workingFormat: CIFormat.RGBAh, .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false
        ])
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

        let duos = ["2856", "2835", "2900"]
        let single = args.count == 3 ? ["2418", "2482", "2575", "2600"] : []
        for id in duos + single {
            let duo = duos.contains(id)
            let faceCount = duo ? 2 : 1
            let copies = duo ? d : URL(fileURLWithPath: args[2])
            let src = root.appendingPathComponent(id + ".CR3")
            try fm.copyItem(at: copies.appendingPathComponent(id + ".CR3"), to: src)
            // Release each private RAW copy once its document has closed.
            defer { try? fm.removeItem(at: src) }

            let db = DataCoreManager.shared
            let kind: Int16 = ["2835", "2482", "2600"].contains(id) ? 1 : 0
            let file = test.appendingPathComponent(id + (kind == 0 ? ".cosessiondb" : ".cocatalogdb"))
            try db.createDatabase(at: file, for: kind)
            defer { db.closeDatabase() }
            let uuid = UUID().uuidString
            let pk = try db.writer().registerImportedImage(
                uuid: UUID().uuidString, path: src.path, fileName: src.lastPathComponent, copyIntoCatalog: false)
            try db.writer().createVariant(uuid: uuid, imagePK: pk)
            try db.writer().createVariant(uuid: UUID().uuidString, imagePK: pk)
            try db.execute(
                query:
                    "UPDATE ZVARIANTLAYER SET ZROTATION=270,ZFLIP=0 WHERE Z_ENT IN (18,20); UPDATE ZIMAGE SET ZWIDTH=6720,ZHEIGHT=4480;"
            )
            func load() throws -> ImageBase {
                guard
                    let item = try DatabaseImageLoader.loadImages(
                        reader: db.reader(), databaseURL: file, context: context
                    ).first
                else { throw CheckFailed("No variant loaded") }
                guard item.variants.count == 2, item.path == src.standardizedFileURL.path else {
                    print("path mismatch", item.path, src.path)
                    throw CheckFailed("Incorrect variant or location")
                }
                return item
            }
            var base = try load()
            var variant = base.variants.first { $0.variantUUID == uuid }!
            let initial = COVariantHistorySnapshot(variant: variant)
            let start = Date()
            guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                properties[kCGImagePropertyOrientation] as? Int == 8
            else { throw CheckFailed("Expected EXIF 8") }
            controller.bind(to: variant)
            tick()
            // SwiftUI can schedule the tab's .task after the first run-loop tick.
            while controller.retouchTargets.isEmpty && !controller.retouchPreviewFailed
                && start.timeIntervalSinceNow > -12 { tick() }
            print(
                id, "detected", controller.retouchTargets.count, Int(-1000 * start.timeIntervalSinceNow), "ms",
                controller.retouchTargets.map { $0.rect })
            guard controller.retouchTargets.count == faceCount, !variant.isModified,
                initial.isEquivalent(to: COVariantHistorySnapshot(variant: variant))
            else { throw CheckFailed("Detection must only navigate") }
            tick()
            tick()
            try snap("initial" + id, 280)
            click(78, 55)
            print("selected", controller.selectedRetouchFaceIndex as Any)
            guard controller.selectedRetouchFaceIndex == 0 else {
                throw CheckFailed("First thumbnail did not receive click")
            }
            if id == "2856" {
                tick()
                try snap("face", 280)
            }
            var eyeBoxes: [CGRect] = []
            var mouthBox = CGRect.null
            func export(_ name: String) throws -> ([UInt8], Int, Int) {
                let time = Date()
                let recipe = OutputRecipe(name: name, recipe: MCRecipe(dictionary: [:]), context: context)
                recipe.format = .png
                recipe.fileNameTokens = id + name
                recipe.scaleType = .longEdge
                recipe.scaleValue = 1200
                var finished = false
                let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: test) { _ in finished = true
                }
                while !finished && time.timeIntervalSinceNow > -95 { tick() }
                print("export", id, name, job.status, Int(-1000 * time.timeIntervalSinceNow), "ms")
                let output = URL(fileURLWithPath: job.destinationPath).standardizedFileURL
                guard job.status == .completed, output.deletingLastPathComponent().path == test.standardizedFileURL.path,
                    let ci = CIImage(contentsOf: output)
                else { throw CheckFailed("Export failed") }
                defer { try? fm.removeItem(at: output) }
                if name == "before" {
                    let request = VNDetectFaceLandmarksRequest()
                    try VNImageRequestHandler(ciImage: ci, orientation: .up).perform([request])
                    let faces = (request.results ?? []).map {
                        CGRect(
                            x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width,
                            height: $0.boundingBox.height)
                    }
                    for target in controller.retouchTargets {
                        let center = CGPoint(x: target.rect.midX, y: target.rect.midY)
                        guard faces.contains(where: { $0.contains(center) }) else {
                            throw CheckFailed("Thumbnail and export disagree about face location")
                        }
                    }
                    // The detector under test and the mask share coordinates.
                    // Independently locate the eyes and mouth on the PNG.
                    let rect = controller.retouchTargets[0].rect
                    guard let index = faces.firstIndex(where: { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) }),
                          let landmarks = request.results?[index].landmarks else {
                        throw CheckFailed("No independent landmark reference")
                    }
                    func box(_ region: VNFaceLandmarkRegion2D?) -> CGRect {
                        guard let region else { return .null }
                        return region.pointsInImage(imageSize: ci.extent.size).reduce(CGRect.null) { area, p in
                            area.union(CGRect(x: p.x, y: ci.extent.height - p.y, width: 0, height: 0))
                        }
                    }
                    eyeBoxes = [box(landmarks.leftEye), box(landmarks.rightEye)]
                    mouthBox = box(landmarks.innerLips)
                }
                let w = Int(ci.extent.width)
                let h = Int(ci.extent.height)
                var bytes = [UInt8](repeating: 0, count: w * h * 4)
                renderer.render(
                    ci, toBitmap: &bytes, rowBytes: w * 4, bounds: ci.extent, format: .RGBA8, colorSpace: rgb)
                return (bytes, w, h)
            }
            let (original, w, hh) = try export("before")
            guard w == 800, hh == 1200 else { throw CheckFailed("Wrong output size") }
            let undo = COUndoRedoManager.shared
            func amount(_ value: Double) {
                if duo { controller.retouchEyesBothIris = value }
                else { controller.retouchTeethBrightness = value }
                controller.flushPendingAdjustments()
            }
            func currentAmount() -> Double {
                duo ? controller.retouchEyesBothIris : controller.retouchTeethBrightness
            }
            func settings() -> [IC_LocalAdjustCfg] {
                VariantProcessSettingsBuilder.makeSettings(for: variant).portraitAdjustments
            }
            let target = controller.retouchTargets[0].rect
            func fullCrop() throws -> (bytes: [UInt8], rect: CGRect, size: CGSize) {
                // Isolate mask interpolation before the downstream detail
                // filters spread the change to adjacent pixels. BatchQueue
                // still exercises all four settings at their real values.
                var development = VariantProcessSettingsBuilder.makeSettings(for: variant)
                development.sharpening.amount = 0
                development.noiseReduction.luminance = 0
                development.noiseReduction.color = 0
                development.noiseReduction.singlePixel = 0
                guard let image = RawImageEngine.shared.developImage(
                    at: src, with: development, quality: .export
                ) else { throw CheckFailed("Failed to develop before resizing") }
                let size = image.extent.size
                let region = target.applying(CGAffineTransform(scaleX: size.width, y: size.height))
                    .insetBy(dx: -16, dy: -16).integral.intersection(CGRect(origin: .zero, size: size))
                let bounds = CGRect(x: image.extent.minX + region.minX, y: image.extent.maxY - region.maxY,
                                    width: region.width, height: region.height)
                let rowBytes = Int(bounds.width) * 4
                var bytes = [UInt8](repeating: 0, count: rowBytes * Int(bounds.height))
                developmentRenderer.render(image, toBitmap: &bytes, rowBytes: rowBytes, bounds: bounds,
                                           format: .RGBA8, colorSpace: rgb)
                return (bytes, region, size)
            }
            let unscaled = try fullCrop()
            func covered(_ point: CGPoint, _ masks: [IC_LocalAdjustCfg], radius: Int) -> Bool {
                // Invert the captured 270-degree pose into each stored sensor crop.
                masks.contains { op in
                    guard let samples = op.maskData, let frame = op.portraitPlacement else { return false }
                    let x = Int((1 - point.y) * CGFloat(frame.width)) - frame.x
                    let y = Int(point.x * CGFloat(frame.height)) - frame.y
                    let left = max(0, x - radius), right = min(op.maskWidth, x + radius + 1)
                    let top = max(0, y - radius), bottom = min(op.maskHeight, y + radius + 1)
                    guard left < right, top < bottom else { return false }
                    for row in top..<bottom {
                        for col in left..<right where samples[row * op.maskWidth + col] > 0 { return true }
                    }
                    return false
                }
            }
            func checkDelta(_ edited: [UInt8], _ label: String, expectChange: Bool) throws {
                let masks = settings()
                let unscaledAfter = try fullCrop()
                guard unscaledAfter.rect == unscaled.rect, unscaledAfter.size == unscaled.size else {
                    throw CheckFailed("Development extent changed")
                }
                var fullCount = 0, fullOutside = 0
                let stride = Int(unscaled.rect.width)
                for i in 0..<(unscaled.bytes.count / 4) {
                    let k = 4 * i
                    if unscaled.bytes[k] == unscaledAfter.bytes[k] && unscaled.bytes[k+1] == unscaledAfter.bytes[k+1]
                        && unscaled.bytes[k+2] == unscaledAfter.bytes[k+2] { continue }
                    fullCount += 1
                    let point = CGPoint(x: (unscaled.rect.minX + CGFloat(i % stride) + 0.5) / unscaled.size.width,
                                        y: (unscaled.rect.minY + CGFloat(i / stride) + 0.5) / unscaled.size.height)
                    if !covered(point, masks, radius: 1) { fullOutside += 1 }
                }
                print("unscaled", id, label, unscaled.size, fullCount, "outside", fullOutside)
                guard (fullCount > 0) == expectChange, fullOutside == 0 else { throw CheckFailed("Unscaled coverage") }
                let rects = controller.retouchTargets.map { $0.rect }
                var changed = [0, 0, 0], maximum = 0, outside = 0, fringe = 0, fringeMax = 0
                var peak = CGPoint.zero
                guard edited.count == original.count else { throw CheckFailed("Export dimensions changed") }
                for i in 0..<(w * hh) {
                    var diff = 0
                    for j in 0..<3 { diff = max(diff, abs(Int(original[4 * i + j]) - Int(edited[4 * i + j]))) }
                    if diff == 0 { continue }
                    let point = CGPoint(x: (CGFloat(i % w) + 0.5) / CGFloat(w), y: (CGFloat(i / w) + 0.5) / CGFloat(hh))
                    changed[rects.firstIndex { $0.contains(point) } ?? 2] += 1
                    if diff > maximum {
                        maximum = diff
                        peak = CGPoint(x: point.x * CGFloat(w), y: point.y * CGFloat(hh))
                    }
                    // Keep the unscaled gate strict. At 1200 px, Lanczos
                    // and mask interpolation also affect neighboring samples.
                    if !covered(point, masks, radius: 3) {
                        fringe += 1
                        fringeMax = max(fringeMax, diff)
                        if !covered(point, masks, radius: 5) && (diff > 1 || !covered(point, masks, radius: 6)) { outside += 1 }
                    }
                }
                print("delta", id, label, changed, "max", maximum, "outside", outside, "masks", masks.count,
                      "fringe", fringe, fringeMax)
                if expectChange && label != "skin" {
                    let features = label == "teeth" ? [mouthBox] : eyeBoxes
                    print("landmark", id, label, peak, features)
                    guard features.contains(where: { $0.contains(peak) }) else {
                        throw CheckFailed("Peak change missed the independent landmark")
                    }
                }
                guard (changed[0] > 0) == expectChange, changed[1] == 0, changed[2] == 0, outside == 0 else {
                    throw CheckFailed("Unexpected changed pixels for " + label)
                }
            }

            // Both eyes on three two-person portraits. One mouth on each
            // single portrait, including a negative control with closed lips.
            let expected = id != "2575"
            amount(92)
            let count = settings().count
            guard let first = CORetouchFaceDetectionManager.SettingsKeys.records(in: variant.mcVariant)?.first,
                  let encoded = first[CORetouchFaceDetectionManager.Geometry.key] as? Data,
                  let geometry = try? JSONDecoder().decode(CORetouchFaceDetectionManager.Geometry.self, from: encoded),
                  geometry.landmarks.regions != nil else { throw CheckFailed("Expected a persisted segmentation") }
            print("geometry", id, encoded.count, "bytes")
            guard count == (expected ? 1 : 0) else {
                throw CheckFailed("Unexpected number of iris or teeth masks")
            }
            let (after, _, _) = try export("after")
            try checkDelta(after, duo ? "iris" : "teeth", expectChange: expected)
            amount(0)
            let (zero, _, _) = try export("zero")
            guard zero == original else { throw CheckFailed("Reset not neutral") }
            amount(92)
            if duo {
                controller.selectRetouchFace(1)
                guard currentAmount() == 0 else { throw CheckFailed("Sibling modified") }
            }
            undo.undo(for: variant)
            guard settings().isEmpty else { throw CheckFailed("Undo failed") }
            undo.redo(for: variant)
            guard settings().count == count else { throw CheckFailed("Redo failed") }
            controller.selectRetouchFace(0)
            tick()
            click(218, 12)
            guard controller.retouchVisible == false, settings().isEmpty else { throw CheckFailed("Visibility") }
            let (hidden, _, _) = try export("hidden")
            guard hidden == original else { throw CheckFailed("Hidden correction affected the export") }
            controller.bind(to: nil)
            tick()
            db.closeDatabase()
            try db.openDatabase(at: file)
            base = try load()
            variant = base.variants.first { $0.variantUUID == uuid }!
            guard let sibling = base.variants.first(where: { $0 !== variant }),
                sibling.mcVariant?.objectForKey("ZRETOUCHINGLAYERS") == nil
            else { throw CheckFailed("Edit leaked into another variant") }
            controller.bind(to: variant)
            guard controller.retouchTargets.count == faceCount, controller.selectedRetouchFaceIndex == nil else {
                throw CheckFailed("Unexpected restored selection")
            }
            controller.selectRetouchFace(0)
            guard currentAmount() == 92, controller.retouchVisible == false, settings().isEmpty else {
                throw CheckFailed("Per-face value or visibility missing")
            }
            controller.toggleRetouchVisibility()
            let (reopened, _, _) = try export("reopened")
            guard reopened == after else { throw CheckFailed("Pixels changed on reopen") }
            print("reopened", id, file.pathExtension, "equal")
            if duo {
                amount(0)
                controller.retouchEyesBothSclera = 85
                controller.flushPendingAdjustments()
                let (sclera, _, _) = try export("sclera")
                try checkDelta(sclera, "sclera", expectChange: true)
                guard sclera != after else { throw CheckFailed("Identical iris and sclera") }
                controller.retouchEyesBothSclera = 0
                if id == "2835" || id == "2900" {
                    // Resolve each side through the production controls.
                    // A shared slider plus one side must saturate only that eye.
                    controller.retouchEyesBothIris = 60
                    controller.retouchEyesLeftIris = 60
                    controller.flushPendingAdjustments()
                    let folded = settings().map { $0.settings.retouching.eyeBrightBothIrisAmount }
                    guard folded.sorted() == [60, 100] else { throw CheckFailed("Per-eye clamp") }
                    amount(0)
                    controller.retouchEyesLeftIris = 92
                    controller.flushPendingAdjustments()
                    let (left, _, _) = try export("left")
                    try checkDelta(left, "left", expectChange: true)
                    controller.retouchEyesLeftIris = 0
                    controller.retouchEyesRightIris = 92
                    controller.flushPendingAdjustments()
                    let (right, _, _) = try export("right")
                    try checkDelta(right, "right", expectChange: true)
                    for i in stride(from: 0, to: original.count, by: 4) {
                        let pixel = i..<(i + 4)
                        let a = left[pixel] != original[pixel], b = right[pixel] != original[pixel]
                        guard !(a && b), after[pixel] == (a ? left[pixel] : right[pixel]) else {
                            throw CheckFailed("Independent eye exports do not reconstruct Both")
                        }
                    }
                    controller.retouchEyesRightIris = 0
                }
                controller.evenSkinAmount = 80
                controller.flushPendingAdjustments()
                let (skin, _, _) = try export("skin")
                try checkDelta(skin, "skin", expectChange: true)
                controller.evenSkinAmount = 0
                controller.blemishAmount = 34
                controller.selectRetouchFace(1)
                controller.evenSkinAmount = 61
                controller.evenSkinTexture = 22
                controller.exposure = 0.3
                controller.selectRetouchFace(0)
                guard controller.blemishAmount == 34, controller.evenSkinAmount == 0 else {
                    throw CheckFailed("Blemish edit lost")
                }
                controller.resetIndividualRetouch()
                controller.selectRetouchFace(1)
                guard controller.evenSkinAmount == 61, controller.evenSkinTexture == 22, controller.blemishAmount == 0
                else { throw CheckFailed("Individual reset crossed faces") }
            }
            controller.bind(to: nil)
            tick()
            withExtendedLifetime(base) {}
        }
        print("checks done")
    }
}

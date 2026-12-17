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
        guard CommandLine.arguments.count == 2 else { throw CheckFailed("Expected a directory of CR3 copies") }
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
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

        for id in ["2856", "2835", "2900"] {
            let src = root.appendingPathComponent(id + ".CR3")
            try fm.copyItem(at: d.appendingPathComponent(id + ".CR3"), to: src)

            let db = DataCoreManager.shared
            let kind: Int16 = id == "2835" ? 1 : 0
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
            while controller.isDetectingRetouchFaces && start.timeIntervalSinceNow > -12 { tick() }
            print(
                id, "detected", controller.retouchTargets.count, Int(-1000 * start.timeIntervalSinceNow), "ms",
                controller.retouchTargets.map { $0.rect })
            guard controller.retouchTargets.count == 2, !variant.isModified,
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
                guard job.status == .completed,
                    let ci = CIImage(contentsOf: URL(fileURLWithPath: job.destinationPath))
                else { throw CheckFailed("Export failed") }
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
                }
                let w = Int(ci.extent.width)
                let h = Int(ci.extent.height)
                var bytes = [UInt8](repeating: 0, count: w * h * 4)
                renderer.render(
                    ci, toBitmap: &bytes, rowBytes: w * 4, bounds: ci.extent, format: .RGBA8, colorSpace: rgb)
                return (bytes, w, h)
            }
            let (original, w, hh) = try export("before")
            controller.retouchTeethBrightness = 92
            controller.flushPendingAdjustments()
            let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
            print("masks", settings.portraitAdjustments.count)
            guard settings.portraitAdjustments.count == 1 else { throw CheckFailed("Expected exactly one mask") }
            guard w == 800, hh == 1200 else { throw CheckFailed("Wrong output size") }
            let (after, wa, ha) = try export("after")
            guard wa == w, ha == hh else { throw CheckFailed("Edit changed dimensions") }
            controller.retouchTeethBrightness = 0
            controller.flushPendingAdjustments()
            let (before, _, _) = try export("zero")
            controller.retouchTeethBrightness = 92
            controller.flushPendingAdjustments()
            print("zero changed vs original", zip(original, before).filter { $0 != $1 }.count)
            print("changed channel samples", zip(after, before).filter { $0 != $1 }.count)
            var changes = [0, 0, 0]
            var maxDelta = [0, 0, 0]
            var minX = w
            var minY = hh
            var maxX = 0
            var maxY = 0
            let rects = controller.retouchTargets.map { $0.rect }
            for i in 0..<(w * hh) {
                var diff = 0
                for j in 0..<3 { diff = max(diff, abs(Int(before[4 * i + j]) - Int(after[4 * i + j]))) }
                if diff == 0 { continue }
                let x = i % w
                let y = i / w
                let point = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(w), y: (CGFloat(y) + 0.5) / CGFloat(hh))
                let channel = rects.firstIndex(where: { $0.contains(point) }) ?? 2
                changes[channel] += 1
                maxDelta[channel] = max(maxDelta[channel], diff)
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
            print("delta", id, w, hh, changes, maxDelta, "box", minX, minY, maxX, maxY)
            guard before == original, changes[0] > 0, changes[1] == 0, changes[2] == 0 else {
                throw CheckFailed("Change outside first face or nonzero reset")
            }
            controller.selectRetouchFace(1)
            guard controller.retouchTeethBrightness == 0 else {
                throw CheckFailed("Teeth adjustment leaked into sibling face")
            }
            COUndoRedoManager.shared.undo(for: variant)
            guard VariantProcessSettingsBuilder.makeSettings(for: variant).portraitAdjustments.isEmpty else {
                throw CheckFailed("Undo failed")
            }
            COUndoRedoManager.shared.redo(for: variant)
            guard VariantProcessSettingsBuilder.makeSettings(for: variant).portraitAdjustments.count == 1 else {
                throw CheckFailed("Redo failed")
            }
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
            guard controller.retouchTargets.count == 2, controller.selectedRetouchFaceIndex == nil else {
                throw CheckFailed("Unexpected restored selection")
            }
            controller.selectRetouchFace(0)
            guard controller.retouchTeethBrightness == 92 else {
                print("unexpected value", controller.retouchTeethBrightness)
                throw CheckFailed("Per-face value missing")
            }
            let (reopened, _, _) = try export("reopened")
            guard reopened == after else {
                print("reopen delta", zip(reopened, after).filter { $0 != $1 }.count)
                throw CheckFailed("Pixels changed on reopen")
            }
            print("reopened", id, file.pathExtension, "equal")
            controller.blemishAmount = 34
            controller.selectRetouchFace(1)
            controller.evenSkinAmount = 61
            controller.evenSkinTexture = 22
            controller.exposure = 0.3
            controller.selectRetouchFace(0)
            guard controller.blemishAmount == 34, controller.evenSkinAmount == 0,
                controller.retouchTeethBrightness == 92
            else { throw CheckFailed("Blemish edit lost") }
            controller.resetIndividualRetouch()
            controller.selectRetouchFace(1)
            guard controller.evenSkinAmount == 61, controller.evenSkinTexture == 22, controller.blemishAmount == 0
            else { throw CheckFailed("Individual reset crossed faces") }
            controller.bind(to: nil)
            tick()
            withExtendedLifetime(base) {}
        }
        print("checks done")
    }
}

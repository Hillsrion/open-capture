import AppKit
import CoreImage
import DataCore
@testable import ImageCore
import SwiftUI
@testable import AppCoreShared
@testable import CaptureOneUI

/// Run only on copies. All mutations happen under one disposable directory.
@main struct LensWorkflowCheck {
    struct Failure: Error {
        let detail: String
        init(_ text: String) { detail = text }
    }

    @MainActor static func main() {
        do { try run() }
        catch {
            print("error:", error)
            exit(1)
        }
    }

    @MainActor static func run() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        setbuf(stdout, nil)
        let fm = FileManager.default
        let test = fm.temporaryDirectory.appendingPathComponent("OpenC1-Lens-" + UUID().uuidString)
        let workspace = test.appendingPathComponent("Workspace")
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: test) }
        COWorkspaceManager.persistenceDirectoryOverride = workspace
        COWorkspaceManager.shared.activeWorkspace = try DefaultWorkspacePresetLoader()
            .makeWorkspace(windowKind: .session, name: "Lens Check")
        let controls = AdjustmentToolController.shared
        let commands = AppCommandCenter.shared
        let panel = VStack {
            LensCorrectionToolView(controller: controls)
            Spacer()
        }.frame(width: 264, height: 340).background(Color(white: 0.15))
        let host = NSHostingView(rootView: panel)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 264, height: 340),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        func tick() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        func click(_ x: CGFloat, _ y: CGFloat) {
            let point = host.convert(NSPoint(x: x, y: host.isFlipped ? y : host.bounds.height - y), to: nil)
            for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .leftMouseUp { NSApplication.shared.postEvent(event, atStart: true) }
                else { window.sendEvent(event) }
            }
            tick()
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
            window.sendEvent(up)
            tick()
        }
        let context = ObjectContext()
        let renderer = CIContext(options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let queue = BatchQueue()
        let restore = ProcessInfo.processInfo.environment["LENS_RESTORE"] == "1"
        for kind in ["session", "catalog", "eip"] {
            let folder = test.appendingPathComponent(kind)
            let inputs = folder.appendingPathComponent("inputs")
            let destination = folder.appendingPathComponent("destination")
            for dir in [inputs, destination] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
            let db = DataCoreManager.shared
            let catalog = kind == "catalog"
            let document = folder.appendingPathComponent(catalog ? "fixture.cocatalogdb" : "fixture.cosessiondb")
            try db.createDatabase(at: document, for: catalog ? 1 : 0)
            defer { controls.bind(to: nil); db.closeDatabase() }
            let start = Date()
            let importer = POImporter()
            importer.settings.destinationFolderType = .customFolder
            importer.settings.destinationCustomPath = destination.path
            importer.settings.alwaysPackAsEIP = kind == "eip"
            for n in 0...1 {
                let raw = inputs.appendingPathComponent("copy\(n).CR3")
                let input = URL(fileURLWithPath: CommandLine.arguments[n + 1])
                try fm.copyItem(at: input, to: raw)
                if restore {
                    let settings = inputs.appendingPathComponent("CaptureOne/Settings153")
                    try fm.createDirectory(at: settings, withIntermediateDirectories: true)
                    let cos = input.deletingLastPathComponent().appendingPathComponent("settings/0D2A" + input.lastPathComponent + ".cos")
                    try fm.copyItem(at: cos, to: settings.appendingPathComponent(raw.lastPathComponent + ".cos"))
                }
                importer.pickedState.setPicked(true, for: raw)
            }
            importer.startImport()
            while case .importing = importer.status, start.timeIntervalSinceNow > -60 { tick() }
            guard case .completed(2) = importer.status else { throw Failure("import \(importer.status)") }
            func load() throws -> [ImageBase] {
                try DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: document, context: context)
                    .sorted { $0.path < $1.path }
            }
            var items = try load()
            guard items.count == 2, items.allSatisfy({ $0.variants.count == 1 && $0.path.hasPrefix(destination.path + "/") }),
                  let first = items[0].primaryVariant, let second = items[1].primaryVariant,
                  LensAdjustment.current(on: first)?.profile == .rf35Macro, LensAdjustment.current(on: first)?.amount == 0,
                  LensAdjustment.current(on: second)?.profile == .rf85Macro, LensAdjustment.current(on: second)?.amount == 100
            else { throw Failure("automatic profile or import location") }
            guard (second.mcVariant?.properties["ZROTATION"] as? NSNumber)?.intValue == 270
            else { throw Failure("imported rotation") }
            print(kind, restore ? "restored" : "automatic", Int(-1000 * start.timeIntervalSinceNow), "ms", items.map(\.size))
            var variant = second
            let uuid = variant.variantUUID
            let source = URL(fileURLWithPath: items[1].path)
            guard (source.pathExtension.lowercased() == "eip") == (kind == "eip") else { throw Failure("extension") }
            controls.bind(to: variant)
            tick()
            if kind == "session", COWorkspaceManager.shared.isToolCollapsed("LensCorrection") {
                click(12, 12)
                for _ in 0..<9 { tick() }
                guard !COWorkspaceManager.shared.isToolCollapsed("LensCorrection") else { throw Failure("expand") }
            }
            if kind == "session", let path = ProcessInfo.processInfo.environment["LENS_PANEL"] {
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path),
                                                                             options: .withoutOverwriting)
                if ProcessInfo.processInfo.environment["LENS_PANEL_ONLY"] == "1" { return }
            }
            if kind == "session" {
                click(64, 121)
                guard !controls.clipDistortedEdges else { throw Failure("Hide Distorted Areas off") }
                click(64, 121)
                guard controls.clipDistortedEdges else { throw Failure("Hide Distorted Areas on") }
                click(153.5, 142)
                print(kind, "clicked Distortion", controls.lensDistortion)
                guard controls.lensDistortion == 50 else { throw Failure("Distortion slider") }
                COUndoRedoManager.shared.undo(for: variant)
                guard controls.lensDistortion == 100 else { throw Failure("slider undo") }
            }
            func export(_ name: String) throws -> [UInt8] {
                let start = Date()
                let recipe = OutputRecipe(name: name, recipe: MCRecipe(dictionary: [:]), context: context)
                recipe.format = .png
                recipe.fileNameTokens = kind + name
                recipe.scaleType = .longEdge
                recipe.scaleValue = 1200
                var finished = false
                let job = queue.addJob(variant: variant, recipe: recipe, outputFolder: folder) { _ in finished = true }
                while !finished && start.timeIntervalSinceNow > -100 { tick() }
                let output = URL(fileURLWithPath: job.destinationPath).standardizedFileURL
                guard job.status == .completed, output.deletingLastPathComponent().path == folder.standardizedFileURL.path,
                      let image = CIImage(contentsOf: output), max(image.extent.width, image.extent.height) == 1200
                else { throw Failure("Export \(name) failed") }
                let w = Int(image.extent.width), h = Int(image.extent.height)
                var pixels = [UInt8](repeating: 0, count: w * h * 4)
                renderer.render(image, toBitmap: &pixels, rowBytes: w * 4, bounds: image.extent,
                                format: .RGBA8, colorSpace: rgb)
                print(kind, name, w, h, Int(-1000 * start.timeIntervalSinceNow), "ms")
                return pixels
            }
            func viewer(_ name: String) throws -> [UInt16] {
                let begin = Date()
                let engine = RawImageEngine.shared
                let settings = controls.toProcessSettings()
                let queued = VariantProcessSettingsBuilder.makeSettings(for: variant)
                guard let image = variant.image, let source = image.maskingImageURL,
                      controls.currentVariant === variant else { throw Failure("selection") }
                let inputSize = image.viewerInputSize(using: settings)
                let map = ICGeometryMapping(sourceSize: inputSize, settings: settings)
                guard let frame = engine.developImage(at: source, with: settings, quality: .render),
                      let full = engine.developForExport(at: source, with: queued, requiresFullSource: true)
                else { throw Failure("render \(name)") }
                print(kind, name, inputSize, "map", map.outputSize, "viewer", frame.extent, "export", full.extent)
                guard frame.extent == full.extent, full.extent.size == map.outputSize,
                      full.extent.height > full.extent.width else { throw Failure("orientation or crop \(name)") }
                guard let repair = engine.developNativeViewerFrame(at: source, expectedRawSize: image.size,
                                                                   with: settings), repair.image.extent == full.extent
                else { throw Failure("repair frame") }
                var samples = [UInt16]()
                var maximum = 0, differences = 0
                for f in [0.1, 0.3, 0.5, 0.7, 0.9] {
                    let p = CGPoint(x: f, y: 1 - f)
                    guard let handle = map.outputNormalizedPoint(fromSourceNormalizedPoint: p),
                          let back = map.sourceNormalizedPoint(fromOutputNormalizedPoint: handle),
                          hypot(back.x - p.x, back.y - p.y) < 1e-6 else { throw Failure("mask \(name)") }
                    do {
                        let rawPoint = CGPoint(x: p.x * inputSize.width, y: (1 - p.y) * inputSize.height)
                        let crop = repair.cropPixelRect
                        let outputPoint = CGPoint(x: crop.minX + handle.x * crop.width, y: crop.maxY - handle.y * crop.height)
                        guard let point = repair.rawCanvas.canvasPoint(fromRawPoint: rawPoint),
                              hypot(point.x - outputPoint.x, point.y - outputPoint.y) < 0.01 else {
                            throw Failure("repair mask coordinate")
                        }
                    }
                    let rect = CGRect(x: floor(handle.x * full.extent.width) - 64,
                                      y: floor((1 - handle.y) * full.extent.height) - 64, width: 128, height: 128)
                    func render(_ image: CIImage) -> [UInt16] {
                        var pixels = [UInt16](repeating: 0, count: 128 * 128 * 4)
                        renderer.render(image, toBitmap: &pixels, rowBytes: 1024, bounds: rect,
                                        format: .RGBA16, colorSpace: rgb)
                        return pixels
                    }
                    let a = render(frame), b = render(full)
                    for (left, right) in zip(a, b) where left != right {
                        maximum = max(maximum, abs(Int(left) - Int(right)))
                        differences += 1
                    }
                    if render(repair.image) != b { throw Failure("repair pixels") }
                    samples += a
                }
                print(kind, name, "RGBA16", samples.count, "differences", differences, "maximum", maximum,
                      Int(-1000 * begin.timeIntervalSinceNow), "ms")
                guard maximum == 0 else { throw Failure("pixels \(name)") }
                return samples
            }
            let history = COUndoRedoManager.shared
            variant = first
            controls.bind(to: variant)
            let firstBaseline = try viewer("RF35")
            let firstPNG = try export("RF35")
            controls.changeLens(amount: 100)
            guard controls.lensDistortion == 100, try viewer("RF35Full") != firstBaseline,
                  try export("RF35Full") != firstPNG else { throw Failure("35 mm correction") }
            controls.resetLens()
            guard controls.lensDistortion == 0, try viewer("RF35Reset") == firstBaseline
            else { throw Failure("35 mm reset") }
            variant = second
            controls.bind(to: variant)
            let baseline = try viewer("RF85")
            let png = try export("RF85")
            controls.changeLens(amount: 0)
            guard controls.lensDistortion == 0, try viewer("Off") != baseline, try export("Off") != png
            else { throw Failure("neutral") }
            history.undo(for: variant)
            guard controls.lensDistortion == 100, try viewer("Undo") == baseline else { throw Failure("undo") }
            history.redo(for: variant)
            guard controls.lensDistortion == 0 else { throw Failure("redo") }
            controls.changeLens(profile: .rf35Macro, amount: 75, hide: false)
            let manual = try viewer("Manual")
            let pngManual = try export("Manual")
            guard controls.lensProfile == .rf35Macro, !controls.clipDistortedEdges, manual != baseline,
                  pngManual != png, controls.lensMessage == nil else { throw Failure("manual") }
            let t = Date()
            controls.beginLCCAnalysis(for: first, technical: false)
            while controls.lccTaskID != nil && t.timeIntervalSinceNow > -30 { tick() }
            guard let lcc = try LCCAdjustment.current(on: first) else { throw Failure("LCC reference") }
            // Copy an explicit optics edit and a calibration in one action.
            // A rejected SQL write must leave both the file and history intact.
            controls.bind(to: first)
            controls.changeLens(amount: 50)
            let snapshot = COVariantHistorySnapshot(variant: first)
            controls.resetLens()
            controls.bind(to: variant)
            var selection = COToolCheckboxState()
            selection.details = true
            let applicator = COAdjustmentApplicationService()
            if kind == "session" {
                try db.execute(query: """
                    CREATE TRIGGER reject_lens BEFORE UPDATE OF ZLENSDISTORTION ON ZVARIANTLAYER
                    BEGIN SELECT RAISE(ABORT, 'reject lens'); END;
                    """)
                let prior = try NativeImageSettings.read(for: source)?.variants.first
                applicator.apply(snapshot: snapshot, to: [variant], state: selection)
                let after = try NativeImageSettings.read(for: source)?.variants.first
                guard let earlier = prior?.adjustments["ZLENSDISTORTION"] as? String,
                      earlier == after?.adjustments["ZLENSDISTORTION"] as? String,
                      after?.adjustments["ZLENSLCC"] == nil, try LCCAdjustment.current(on: variant) == nil,
                      LensAdjustment.current(on: variant)?.amount == 75 else { throw Failure("joint rollback") }
                try db.execute(query: "DROP TRIGGER reject_lens")
                commands.notice = nil
            }
            applicator.apply(snapshot: snapshot, to: [variant], state: selection)
            guard LensAdjustment.current(on: variant)?.amount == 50, try LCCAdjustment.current(on: variant) == lcc
            else { throw Failure("joint clipboard") }
            history.undo(for: variant)
            guard controls.lensDistortion == 75, try LCCAdjustment.current(on: variant) == nil
            else { throw Failure("joint undo") }
            history.redo(for: variant)
            guard controls.lensDistortion == 50, try LCCAdjustment.current(on: variant) == lcc
            else { throw Failure("joint redo") }
            history.undo(for: variant)
            print(kind, "PASS clipboard with LCC")
            try controls.commitLCC(lcc, to: variant)
            let combined = try viewer("Combined")
            let pngCombined = try export("Combined")
            guard combined != manual, pngCombined != pngManual else { throw Failure("LCC") }
            controls.bind(to: first)
            guard controls.lensProfile == .rf35Macro, controls.lensDistortion == 0 else { throw Failure("selection") }
            controls.bind(to: nil)
            db.closeDatabase()
            try db.openDatabase(at: document)
            items = try load()
            guard let reopened = items[1].primaryVariant, reopened.variantUUID == uuid else { throw Failure("reopen") }
            variant = reopened
            controls.bind(to: variant)
            guard controls.lensProfile == .rf35Macro, controls.lensDistortion == 75, !controls.clipDistortedEdges,
                  try LCCAdjustment.current(on: variant) == lcc, try viewer("Reopen") == combined,
                  try export("Reopen") == pngCombined else { throw Failure("persistence") }
            commands.resetTool("LensCorrection")
            guard controls.lensProfile == .rf85Macro, controls.lensDistortion == 100, controls.clipDistortedEdges,
                  try LCCAdjustment.current(on: variant) == lcc else { throw Failure("tool isolation") }
            commands.resetTool("LCC")
            guard try viewer("Reset") == baseline, try export("Reset") == png else { throw Failure("reset") }
            print(kind, restore ? "PASS restored" : "PASS automatic", "manual, history, LCC, reopen, PNG, reset")
        }
    }
}

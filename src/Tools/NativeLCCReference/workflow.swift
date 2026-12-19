import AppKit
import CoreImage
import DataCore
import ImageCore
import SwiftUI
@testable import AppCoreShared
@testable import CaptureOneUI

/// Run only on copies. All mutations happen under one disposable directory.
@main struct LCCWorkflowCheck {
    struct Failure: Error {
        let detail: String
        init(_ text: String) { detail = text }
    }

    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        setbuf(stdout, nil)
        let fm = FileManager.default
        let test = fm.temporaryDirectory.appendingPathComponent("OpenC1-LCC-" + UUID().uuidString)
        let workspace = test.appendingPathComponent("Workspace")
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: test) }
        COWorkspaceManager.persistenceDirectoryOverride = workspace
        COWorkspaceManager.shared.activeWorkspace = try DefaultWorkspacePresetLoader()
            .makeWorkspace(windowKind: .session, name: "LCC Check")
        let controls = AdjustmentToolController.shared
        let commands = AppCommandCenter.shared
        let panel = VStack {
            LCCToolView(controller: controls)
            Spacer()
        }.frame(width: 264, height: 245).background(Color(white: 0.15))
        let host = NSHostingView(rootView: panel)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 264, height: 245),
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
        for (index, kind) in ["session", "catalog", "eip"].enumerated() {
            let folder = test.appendingPathComponent(kind)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let db = DataCoreManager.shared
            let catalog = kind == "catalog"
            let document = folder.appendingPathComponent(catalog ? "fixture.cocatalogdb" : "fixture.cosessiondb")
            try db.createDatabase(at: document, for: catalog ? 1 : 0)
            defer { controls.bind(to: nil); db.closeDatabase() }
            var sources: [URL] = []
            for n in 0...1 {
                let raw = folder.appendingPathComponent("copy\(n).CR3")
                try fm.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[n + 1]), to: raw)
                var source = raw
                if kind == "eip" {
                    source = raw.deletingPathExtension().appendingPathExtension("eip")
                    try EIPManager.shared.packToEIP(rawURL: raw, settingsURL: nil, iccURL: nil, outputURL: source)
                }
                sources.append(source)
                let pk = try db.writer().registerImportedImage(uuid: UUID().uuidString, path: source.path,
                                                               fileName: source.lastPathComponent, copyIntoCatalog: false)
                for _ in 0...1 { try db.writer().createVariant(uuid: UUID().uuidString, imagePK: pk) }
            }
            try db.execute(query: "UPDATE ZVARIANTLAYER SET ZROTATION=0,ZFLIP=0 WHERE Z_ENT IN (18,20); UPDATE ZIMAGE SET ZWIDTH=6720,ZHEIGHT=4480;")
            func load() throws -> [ImageBase] {
                try DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: document, context: context)
                    .sorted { $0.path < $1.path }
            }
            var items = try load()
            guard items.count == 2, items.allSatisfy({ $0.variants.count == 2 }) else { throw Failure("import") }
            let reference = items[0].variants[0]
            var variant = items[1].variants[0]
            let uuid = variant.variantUUID
            let sibling = items[1].variants[1]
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
            func viewer() throws -> [UInt16] {
                guard let frame = RawImageEngine.shared.developNativeViewerFrame(at: sources[1],
                        expectedRawSize: CGSize(width: 6720, height: 4480), with: controls.toProcessSettings())
                else { throw Failure("Viewer") }
                var result = [UInt16]()
                for f in [0.15, 0.5, 0.85] {
                    let rect = CGRect(x: floor(frame.image.extent.width * f), y: floor(frame.image.extent.height * f),
                                      width: 128, height: 128)
                    var pixels = [UInt16](repeating: 0, count: 128 * 128 * 4)
                    renderer.render(frame.image, toBitmap: &pixels, rowBytes: 1024, bounds: rect,
                                    format: .RGBA16, colorSpace: rgb)
                    result += pixels
                }
                return result
            }
            controls.bind(to: variant)
            let neutral = try export("Neutral")
            let neutralViewer = try viewer()
            let start = Date()
            controls.beginLCCAnalysis(for: reference, technical: index == 1)
            while controls.lccTaskID != nil && start.timeIntervalSinceNow > -15 { tick() }
            guard let profile = try LCCAdjustment.current(on: reference), try LCCAdjustment.current(on: variant) == nil
            else { throw Failure("Browser targeting or calibration") }
            print(kind, "calibration", profile.data.count, "bytes", Int(-1000 * start.timeIntervalSinceNow), "ms")
            controls.bind(to: reference)
            commands.copyAdjustmentsForTool("LCC")
            controls.bind(to: variant)
            commands.pasteAdjustmentsForTool("LCC")
            guard try LCCAdjustment.current(on: variant) == profile else { throw Failure("copy") }
            let color = try export("Color")
            guard color != neutral else { throw Failure("no color effect") }
            if index == 0 {
                tick()
                click(14, 62)
                guard !controls.isLCCActive, try viewer() == neutralViewer else { throw Failure("Color Cast off") }
                click(14, 62)
                guard controls.isLCCActive else { throw Failure("Color Cast on") }
                click(14, 100)
                guard controls.lccLightFalloffEnabled else { throw Failure("Uniform Light on") }
                click(162, 121)
                print("session clicked", controls.lccLightFalloffAmount)
                guard controls.lccLightFalloffAmount == 65 else { throw Failure("Uniform Light slider") }
            } else {
                controls.changeLCC(uniform: true, amount: 65)
            }
            tick()
            if index == 0, let path = ProcessInfo.processInfo.environment["LCC_PANEL"] {
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path),
                                                                             options: .withoutOverwriting)
            }
            let both = try export("Both")
            let bothViewer = try viewer()
            guard both != color, bothViewer != neutralViewer, try LCCAdjustment.current(on: sibling) == nil else {
                throw Failure("uniform light or sibling")
            }
            commands.resetTool("LCC")
            guard try viewer() == neutralViewer, try export("Reset") == neutral else { throw Failure("reset") }
            COUndoRedoManager.shared.undo(for: variant)
            guard try viewer() == bothViewer else { throw Failure("undo") }
            COUndoRedoManager.shared.redo(for: variant)
            guard try viewer() == neutralViewer else { throw Failure("redo") }
            COUndoRedoManager.shared.undo(for: variant)
            controls.bind(to: nil)
            db.closeDatabase()
            try db.openDatabase(at: document)
            items = try load()
            guard let reloaded = items[1].variants.first(where: { $0.variantUUID == uuid }) else { throw Failure("reopen") }
            variant = reloaded
            controls.bind(to: variant)
            guard controls.lccLightFalloffAmount == 65, try viewer() == bothViewer,
                  try export("Reopened") == both else { throw Failure("persisted pixels") }
            print(kind, "PASS", "color", zip(neutral, color).filter { $0 != $1 }.count,
                  "light", zip(color, both).filter { $0 != $1 }.count, "viewer", bothViewer.count)
            if catalog {
                // Simulate a missing profile only in this throwaway catalog.
                let file = folder.appendingPathComponent("Adjustments/LCC/\(profile.id).lcc")
                try fm.moveItem(at: file, to: file.appendingPathExtension("offline"))
                controls.bind(to: nil)
                db.closeDatabase()
                try db.openDatabase(at: document)
                items = try load()
                guard let missing = items[1].variants.first(where: { $0.variantUUID == uuid }) else {
                    throw Failure("Missing variant")
                }
                controls.bind(to: missing)
                guard missing.mcVariant?.properties["ZLCC_ERROR"] != nil,
                      RawImageEngine.shared.developImage(at: sources[1], with: controls.toProcessSettings()) == nil,
                      RawImageEngine.shared.developNativeViewerFrame(at: sources[1], expectedRawSize: CGSize(width: 6720, height: 4480),
                                                                    with: controls.toProcessSettings()) == nil else {
                    throw Failure("Missing LCC rendered from a stale pipeline")
                }
                let recipe = OutputRecipe(name: "Missing", recipe: MCRecipe(dictionary: [:]), context: context)
                recipe.format = .png
                recipe.fileNameTokens = "Missing"
                let job = queue.addJob(variant: missing, recipe: recipe, outputFolder: folder)
                let start = Date()
                while (job.status == .pending || job.status == .processing) && start.timeIntervalSinceNow > -30 { tick() }
                guard job.status == .failed, !fm.fileExists(atPath: job.destinationPath) else {
                    throw Failure("Missing LCC export")
                }
                print("catalog PASS missing profile refused by Viewer and PNG")
            }
        }
    }
}

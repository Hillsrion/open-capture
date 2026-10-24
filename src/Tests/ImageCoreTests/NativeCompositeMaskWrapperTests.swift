import Foundation
import XCTest
@testable import ImageCore

final class NativeCompositeMaskWrapperTests: XCTestCase {
    private let a = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let b = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let root = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let c = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let d = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
    private let incoming = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!

    // Genuine 840-byte ImageProcessing flat->compound Add result. Root and first
    // child share UUID 111..., yet have different types, metadata and handles.
    private let nativeAlias = Data(base64Encoded:
        "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBP8AAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//DUNvbXBvc2l0ZU1hc2sAIv///wQCAAAACU1hc2tJbmRleAAi////BAAAAAAIVXNlckluZm8AIgAESW5mbwAiJDExMTExMTExLTExMTEtNDExMS04MTExLTExMTExMTExMTExMf4t//8ETmFtZQAiNHsKICAia2VlcCIgOiAiZmlyc3QiLAogICJTdWJtYXNrTmFtZSIgOiAib2xkLWx1bWEiCn3+Pf5Be////whNYXNrVHlwZQAiBAEBAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+If//CUx1bWFSYW5nZQAi////HAAAgEIAAEBDAAAAAAAAf0MAAAAAAABIQgASNFb+LQNNYXAAAAMJAAD+C/5ER////wlNYXNrSW5kZXgAIv///wQBAAAACFVzZXJJbmZvACIABEluZm8AIiQyMjIyMjIyMi0yMjIyLTQyMjItODIyMi0yMjIyMjIyMjIyMjL+Lf//BE5hbWUAIix7IlN1Ym1hc2tOYW1lIjogImRyYXdpbmciLCAia2VlcCI6ICJzZWNvbmQiff41/kFz////CE1hc2tUeXBlACIEAAAAAP4R//8JQ29tcFBhcmFtACL///8QAQAAAAAAgD8AAAAAAAAAAP4hA01hcAAAAgBA/gr+Q07+R3X+SlD+S0P///8DQmxrACIA/wNIZHIAIv8QAQAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACL/Ag0A/gsDZGF0AAANAqHrSvCP74KBXgCss/4V/kFH/k1G")!

    func testFrozenNativeRootShadowRoundTripsAndCopyPreservesComponentIdentityScope() throws {
        let source = try NativeMaskArchive(data: nativeAlias)
        let graph = try XCTUnwrap(source.compositeMask(for: a))
        XCTAssertEqual(graph.components.map(\.id), [a, b])
        XCTAssertEqual(try graph.rawRaster().pixels, [185, 255, 255, 122, 255, 255])
        XCTAssertTrue(graph.nameData.isEmpty)
        XCTAssertEqual(try json(graph.components[0].nameData)["SubmaskName"] as? String, "old-luma")
        XCTAssertThrowsError(try source.composingMask(root, components: [.init(sourceID: a, id: c)]))
        let scoped = try source.composingMask(root, components: [.init(sourceID: a, id: c, containingRootID: a)])
        let child = try XCTUnwrap(scoped.compositeMask(for: root)?.components.first)
        XCTAssertEqual(try child.archive.cachedLumaMask(for: c)?.raster.pixels, [161, 255, 255, 77, 255, 255])
        XCTAssertEqual(child.nameData, graph.components[0].nameData)
        XCTAssertThrowsError(try source.compositionParameters(for: a, containingRootID: b))
        let copied = try source.copyingMask(a, to: root)
        let copy = try XCTUnwrap(copied.compositeMask(for: root))
        XCTAssertEqual(try copy.rawRaster(), try graph.rawRaster())
        XCTAssertTrue(Set(copy.components.map(\.id)).isDisjoint(with: [a, b, root]))
        XCTAssertEqual(copy.components.map(\.nameData), graph.components.map(\.nameData))
        XCTAssertEqual(source.serialized(), nativeAlias)
    }

    func testStructuralClonesKeepRootBindingAndAliasInsteadOfOverwritingIdentityMap() throws {
        let source = try NativeMaskArchive(data: nativeAlias)
        var ids = [c, d].makeIterator()
        let clone = try source.cloningMaskIDs { ids.next()! }
        XCTAssertEqual(clone.idMap, [a: c, b: d])
        XCTAssertEqual(clone.archive.masks[0].id, c)
        XCTAssertEqual(clone.archive.masks[0].submasks.map(\.id), [c, d])
        XCTAssertEqual(try clone.archive.compositeMask(for: c)?.rawRaster(), try source.compositeMask(for: a)?.rawRaster())
        let repeated = try source.cloningMasks([a, a], preservingMaskIDs: [a])
        for (index, map) in repeated.idMaps.enumerated() {
            XCTAssertEqual(repeated.archive.masks[index].id, map[a])
            XCTAssertEqual(repeated.archive.masks[index].submasks.first?.id, map[a])
        }
        XCTAssertEqual(repeated.archive.masks.last?.id, a)
        XCTAssertEqual(try NativeMaskArchive(data: repeated.archive.serialized()).masks, repeated.archive.masks)
    }

    func testSiblingAndSeparateRootDuplicatesStillFailClosed() throws {
        var siblings = nativeAlias
        let offset = try XCTUnwrap(siblings.range(of: Data(b.uuidString.utf8)))
        siblings.replaceSubrange(offset, with: Data(a.uuidString.utf8))
        XCTAssertThrowsError(try NativeMaskArchive(data: siblings)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .duplicateMaskID)
        }
        let pixels = NativeMaskArchive.Raster(width: 1, height: 1, pixels: [64])
        var roots = try NativeMaskArchive.drawingMasks([.init(id: a, raster: pixels), .init(id: b, raster: pixels)]).serialized()
        roots.replaceSubrange(try XCTUnwrap(roots.range(of: Data(b.uuidString.utf8))), with: Data(a.uuidString.utf8))
        XCTAssertThrowsError(try NativeMaskArchive(data: roots)) {
            XCTAssertEqual($0 as? NativeMaskArchive.ArchiveError, .duplicateMaskID)
        }
    }

    func testOriginalFlatAddClearsOnlySourceSelectionAndEmitsRootShadow() throws {
        try withOracle { oracle in
            let source = try input(newName: nil)
            let result = try oracle.run("add", source, root: a, component: b)
            let graph = try XCTUnwrap(result.compositeMask(for: a))
            XCTAssertEqual(graph.components.map(\.id), [a, b])
            XCTAssertTrue(graph.nameData.isEmpty)
            let name = try json(graph.components[0].nameData)
            XCTAssertNil(name["SelectedSubmaskIndex"])
            XCTAssertEqual(name["SubmaskName"] as? String, "old-luma")
            XCTAssertEqual(name["keep"] as? String, "source")
            XCTAssertEqual(graph.components[1].nameData, try source.nameData(for: b))
            XCTAssertEqual(try result.copyingMask(a, to: UUID()).masks.count, 2)
            let cloned = try result.cloningMaskIDs()
            let clonedRoot = try XCTUnwrap(cloned.idMap[a])
            let nativeClone = try oracle.run("remove", cloned.archive, root: clonedRoot, component: clonedRoot)
            XCTAssertEqual(try nativeClone.raster(for: clonedRoot).pixels, Array(repeating: 64, count: 6))
            let copyID = UUID()
            let copied = try result.copyingMask(a, to: copyID)
            let copiedChild = try XCTUnwrap(copied.compositeMask(for: copyID)?.components.first?.id)
            let nativeCopy = try oracle.run("remove", copied, root: copyID, component: copiedChild)
            XCTAssertEqual(try nativeCopy.raster(for: copyID).pixels, Array(repeating: 64, count: 6))
            let newLuma = try XCTUnwrap(source.cachedLumaMask(for: incoming))
            let replaceInput = try result.addingCachedLumaMask(newLuma)
            let replaced = try oracle.run("replace", replaceInput, root: a, component: a, incoming: incoming)
            let replacedGraph = try XCTUnwrap(replaced.compositeMask(for: a))
            XCTAssertEqual(replacedGraph.components.map(\.id), [incoming, b])
            XCTAssertEqual(replacedGraph.components[0].composition, graph.components[0].composition)
            XCTAssertEqual(try replacedGraph.components[0].archive.cachedLumaMask(for: incoming)?.raster, newLuma.raster)
            XCTAssertEqual(try json(replacedGraph.components[0].nameData)["SubmaskName"] as? String, "old-luma")
            XCTAssertEqual(try json(replacedGraph.nameData)["SelectedSubmaskIndex"] as? Int, -1)
            // The original can address/remove the shadowed child by parent scope.
            let removed = try oracle.run("remove", result, root: a, component: a)
            XCTAssertNil(try removed.compositeMask(for: a))
            XCTAssertEqual(try removed.raster(for: a).pixels, Array(repeating: 64, count: 6))
        }
    }

    func testOriginalReplaceKeepsOldCompositionPositionAndSelectionWithPreciseNameFallback() throws {
        try withOracle { oracle in
            for newName: String? in [nil, "", "new-luma"] {
                let source = try input(newName: newName)
                let before = try XCTUnwrap(source.compositeMask(for: root))
                let result = try oracle.run("replace", source, root: root, component: c, incoming: incoming)
                let graph = try XCTUnwrap(result.compositeMask(for: root))
                XCTAssertEqual(graph.components.map(\.id), [incoming, d])
                XCTAssertEqual(graph.components[0].composition, before.components[0].composition)
                XCTAssertEqual(graph.components[1].composition, before.components[1].composition)
                let name = try json(graph.components[0].nameData)
                XCTAssertEqual(name["SubmaskName"] as? String, newName ?? "old-luma")
                XCTAssertEqual(name["newSentinel"] as? Bool, true)
                XCTAssertNil(name["keep"])
                let rootName = try json(graph.nameData)
                XCTAssertEqual(rootName["SelectedSubmaskIndex"] as? Int, 1)
                XCTAssertNil(rootName["rootSentinel"])
                XCTAssertEqual(try graph.components[0].archive.cachedLumaMask(for: incoming)?.parameters,
                               try source.cachedLumaMask(for: incoming)?.parameters)
            }
        }
    }

    func testOriginalRemoveCollapsesTwoChildrenAndRecomposesThreeWithoutInventingSelection() throws {
        try withOracle { oracle in
            let source = try input(newName: nil)
            let graph = try XCTUnwrap(source.compositeMask(for: root))
            let collapsed = try oracle.run("remove", source, root: root, component: c)
            XCTAssertNil(try collapsed.compositeMask(for: root))
            XCTAssertEqual(try collapsed.raster(for: root).pixels, Array(repeating: 64, count: 6))
            XCTAssertEqual(try collapsed.compositionParameters(for: root), graph.components[1].composition)
            XCTAssertEqual(try collapsed.nameData(for: root), graph.components[1].nameData)
            let added = try oracle.run("add", source, root: root, component: incoming)
            let three = try XCTUnwrap(added.compositeMask(for: root))
            XCTAssertEqual(three.components.map(\.id), [c, d, incoming])
            XCTAssertTrue(three.nameData.isEmpty)
            let removed = try oracle.run("remove", added, root: root, component: d)
            let two = try XCTUnwrap(removed.compositeMask(for: root))
            XCTAssertEqual(two.components.map(\.id), [c, incoming])
            XCTAssertTrue(two.nameData.isEmpty)
            XCTAssertEqual(two.components.map(\.composition), [three.components[0].composition, three.components[2].composition])
        }
    }

    func testOriginalAddPreservesOpaqueMetadataButClearsSelectionInObjects() throws {
        try withOracle { oracle in
            let base = try input(newName: nil)
            for name in [Data(), Data([0, 255]), Data("not JSON".utf8), Data("[]".utf8),
                         Data("null".utf8), Data("{\"SelectedSubmaskIndex\":\"bad\",\"keep\":true}".utf8)] {
                let source = try base.settingNameData(name, for: a)
                let changed = try oracle.run("add", source, root: a, component: b)
                let child = try XCTUnwrap(changed.compositeMask(for: a)?.components.first)
                if name.isEmpty {
                    XCTAssertEqual(child.nameData, Data("{\n\n}".utf8))
                } else if let object = (try? JSONSerialization.jsonObject(with: name)) as? NSDictionary {
                    let updated = try json(child.nameData)
                    XCTAssertNil(updated["SelectedSubmaskIndex"])
                    XCTAssertEqual(updated["keep"] as? Bool, object["keep"] as? Bool)
                } else { XCTAssertEqual(child.nameData, name) }
            }
        }
    }

    func testOriginalReplaceNormalizesSelectionAndWrongTypedNames() throws {
        try withOracle { oracle in
            let base = try input(newName: nil)
            for value: Any in [NSNull(), 7, true, [], ["x": 1]] {
                let source = try base.settingNameData(JSONSerialization.data(withJSONObject:
                    ["SubmaskName": value, "incoming": true]), for: incoming)
                let result = try oracle.run("replace", source, root: root, component: c, incoming: incoming)
                let component = try XCTUnwrap(result.compositeMask(for: root)?.components.first)
                XCTAssertEqual(NativeMaskMetadata.submaskName(in: component.nameData), "old-luma")
                XCTAssertEqual(try json(component.nameData)["incoming"] as? Bool, true)
            }
            for value: Any in [-1, "1", NSNull(), true, 1.75, [], ["x": 1]] {
                let source = try base.settingNameData(JSONSerialization.data(withJSONObject:
                    ["SelectedSubmaskIndex": value, "rootSentinel": true]), for: root)
                let result = try oracle.run("replace", source, root: root, component: c, incoming: incoming)
                let name = try json(result.nameData(for: root))
                XCTAssertEqual(name["SelectedSubmaskIndex"] as? Int, (value as? NSNumber)?.intValue ?? -1)
                XCTAssertNil(name["rootSentinel"])
            }
            let source = try base.settingNameData(Data(), for: root)
            let result = try oracle.run("replace", source, root: root, component: c, incoming: incoming)
            XCTAssertEqual(try json(result.nameData(for: root))["SelectedSubmaskIndex"] as? Int, -1)
        }
    }

    func testOriginalRemovingOnlyComponentIsNoOpIncludingRootMetadata() throws {
        try withOracle { oracle in
            let source = try input(newName: nil).composingMask(UUID(), components: [.init(sourceID: a, id: UUID())],
                composition: NativeMaskCompositionParameters(opacity: 0.3, mode: .erase),
                nameData: JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": 0, "keep": true]))
            let single = try XCTUnwrap(source.masks.last)
            let result = try oracle.run("remove", source, root: single.id, component: single.submasks[0].id)
            XCTAssertEqual(try result.nameData(for: single.id), try source.nameData(for: single.id))
            XCTAssertEqual(try result.compositionParameters(for: single.id), try source.compositionParameters(for: single.id))
            XCTAssertEqual(result.masks.first?.submasks.map(\.id), single.submasks.map(\.id))
        }
    }

    private func input(newName: String?) throws -> NativeMaskArchive {
        let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        var source = try NativeMaskArchive.cachedLumaMasks([.init(id: a,
            raster: .init(width: 3, height: 2, pixels: [161, 255, 255, 77, 255, 255]), parameters: parameters,
            nameData: JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": 7, "SubmaskName": "old-luma", "keep": "source"]))])
        source = try source.settingDrawingMask(.init(id: b, raster: .init(width: 3, height: 2, pixels: Array(repeating: 64, count: 6)),
                                                     nameData: JSONSerialization.data(withJSONObject: ["SubmaskName": "drawing", "keep": "drawing"])))
        var comp = try NativeMaskCompositionParameters(opacity: 0.375, mode: .intersect).data
        comp.replaceSubrange(1..<4, with: [0x12, 0x34, 0x56])
        comp.replaceSubrange(12..<16, with: [7, 0, 0, 0])
        source = try source.composingMask(root, components: [
            .init(sourceID: a, id: c, composition: NativeMaskCompositionParameters(data: comp)),
            .init(sourceID: b, id: d, composition: NativeMaskCompositionParameters(opacity: 0.5, mode: .subtract))
        ], nameData: JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": 1, "rootSentinel": true]))
        var name: [String: Any] = ["newSentinel": true]
        if let newName { name["SubmaskName"] = newName }
        return try source.addingCachedLumaMask(.init(id: incoming,
            raster: .init(width: 3, height: 2, pixels: [1, 2, 3, 4, 5, 6]), parameters: parameters,
            nameData: JSONSerialization.data(withJSONObject: name)))
    }

    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_COMPOSITE_WRAPPER_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_COMPOSITE_WRAPPER_REFERENCE for original graph-edit comparisons")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NativeCompoundWrapper-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(Oracle(executable: executable, core: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]),
                        processing: XCTUnwrap(env["CAPTURE_NATIVE_IMAGEPROCESSING"]), directory: directory))
    }

    private struct Oracle {
        let executable: String
        let core: String
        let processing: String
        let directory: URL

        func run(_ operation: String, _ source: NativeMaskArchive, root: UUID, component: UUID, incoming: UUID? = nil) throws -> NativeMaskArchive {
            let prefix = directory.appendingPathComponent(UUID().uuidString)
            let input = prefix.appendingPathExtension("input.comask"), output = prefix.appendingPathExtension("output.comask")
            let metadata = prefix.appendingPathExtension("metadata")
            let bytes = source.serialized()
            try bytes.write(to: input)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: input.path)
            var arguments = [core, processing, operation, input.path, output.path, metadata.path, root.uuidString, component.uuidString]
            if let incoming { arguments.append(incoming.uuidString) }
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            XCTAssertEqual(try Data(contentsOf: input), bytes)
            let result = try NativeMaskArchive(data: Data(contentsOf: output))
            XCTAssertEqual(try result.nameData(for: root), try Data(contentsOf: metadata))
            let edit: NativeMaskArchive.GraphEdit
            switch operation {
            case "add": edit = .add(sourceID: component)
            case "replace": edit = .replace(componentID: component, sourceID: try XCTUnwrap(incoming))
            default: edit = .remove(componentID: component)
            }
            let independent = try source.editingGraph(for: root, edit)
            XCTAssertEqual(independent.masks.count, 1)
            try assertEquivalent(independent, result, id: root)
            return result
        }

        private func assertEquivalent(_ actual: NativeMaskArchive, _ expected: NativeMaskArchive, id: UUID) throws {
            XCTAssertEqual(try actual.compositionParameters(for: id), try expected.compositionParameters(for: id))
            let a = try actual.nameData(for: id), b = try expected.nameData(for: id)
            if let aJSON = (try? JSONSerialization.jsonObject(with: a)) as? NSDictionary,
               let bJSON = (try? JSONSerialization.jsonObject(with: b)) as? NSDictionary {
                XCTAssertEqual(aJSON, bJSON)
            } else { XCTAssertEqual(a, b) }
            let aGraph = try actual.compositeMask(for: id), bGraph = try expected.compositeMask(for: id)
            if let aGraph, let bGraph {
                XCTAssertEqual(aGraph.components.map(\.id), bGraph.components.map(\.id))
                XCTAssertEqual(try aGraph.rawRaster(), try bGraph.rawRaster())
                for (aChild, bChild) in zip(aGraph.components, bGraph.components) {
                    try assertEquivalent(aChild.archive, bChild.archive, id: aChild.id)
                }
            } else {
                XCTAssertNil(aGraph); XCTAssertNil(bGraph)
                let aLuma = try actual.cachedLumaMask(for: id), bLuma = try expected.cachedLumaMask(for: id)
                XCTAssertEqual(aLuma?.parameters, bLuma?.parameters)
                XCTAssertEqual(aLuma?.raster, bLuma?.raster)
                if aLuma == nil {
                    XCTAssertEqual(try actual.proceduralParameters(for: id), try expected.proceduralParameters(for: id))
                    XCTAssertEqual(try actual.raster(for: id), try expected.raster(for: id))
                }
            }
        }
    }
}

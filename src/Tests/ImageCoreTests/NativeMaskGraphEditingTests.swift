import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskGraphEditingTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), root = UUID(), childA = UUID(), childB = UUID()

    func testMetadataGettersAndSettersRespectNativeTypesAndOpaqueFailures() throws {
        for value: Any in [3, 2.75, true, false, -7] {
            let data = try JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": value])
            XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: data), (value as! NSNumber).intValue)
        }
        for value: Any in ["3", NSNull(), [2], ["a": 2]] {
            let data = try JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": value, "SubmaskName": value])
            XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: data), -1)
            XCTAssertEqual(NativeMaskMetadata.submaskName(in: data), value as? String)
        }
        let empty = try NativeMaskMetadata.settingSubmaskName("", in: Data())
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: empty), "")
        let selected = try NativeMaskMetadata.settingSelectedSubmaskIndex(9, in: empty)
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: selected), 9)
        let cleared = try NativeMaskMetadata.settingSelectedSubmaskIndex(nil, in: selected)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: cleared), "")
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: cleared), -1)
        for data in [Data([0, 255]), Data("[]".utf8), Data("null".utf8)] {
            XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: data), -1)
            XCTAssertNil(NativeMaskMetadata.submaskName(in: data))
            XCTAssertThrowsError(try NativeMaskMetadata.settingSubmaskName("new", in: data))
        }
    }

    func testFlatAddKeepsLogicalAliasAndNativeCachesWithoutMutatingSource() throws {
        let source = try input()
        let original = source.serialized()
        let changed = try source.editingGraph(for: a, .add(sourceID: b))
        let graph = try XCTUnwrap(changed.compositeMask(for: a))
        XCTAssertEqual(changed.masks.map(\.id), [a])
        XCTAssertEqual(graph.components.map(\.id), [a, b])
        XCTAssertTrue(graph.nameData.isEmpty)
        XCTAssertEqual(graph.composition, try NativeMaskCompositionParameters())
        XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.components[0].nameData), -1)
        XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), "old")
        XCTAssertEqual(try graph.components[0].archive.cachedLumaMask(for: a)?.parameters,
                       try source.cachedLumaMask(for: a)?.parameters)
        XCTAssertEqual(try graph.components[1].archive.raster(for: b), try source.raster(for: b))
        XCTAssertEqual(source.serialized(), original)
        XCTAssertEqual(try NativeMaskAsset(archive: changed, id: a).raster, try graph.rawRaster())
    }

    func testReplacePreservesFullCompositionNameFallbackAndNumericSelection() throws {
        for name: String? in [nil, "", "new"] {
            let source = try input(incomingName: name)
            let before = try XCTUnwrap(source.compositeMask(for: root))
            let changed = try source.editingGraph(for: root, .replace(componentID: childA, sourceID: c))
            let graph = try XCTUnwrap(changed.compositeMask(for: root))
            XCTAssertEqual(graph.components.map(\.id), [c, childB])
            XCTAssertEqual(graph.components.map(\.composition), before.components.map(\.composition))
            XCTAssertEqual(NativeMaskMetadata.submaskName(in: graph.components[0].nameData), name ?? "old")
            XCTAssertEqual(NativeMaskMetadata.selectedSubmaskIndex(in: graph.nameData), 1)
            let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: graph.components[0].nameData) as? [String: Any])
            XCTAssertEqual(metadata["incoming"] as? Bool, true)
            XCTAssertNil(metadata["keep"])
            XCTAssertEqual(try XCTUnwrap(JSONSerialization.jsonObject(with: graph.nameData) as? NSDictionary).count, 1)
        }
    }

    func testRemoveCollapsesDrawingOrLumaAndThreeChildrenRecompose() throws {
        let source = try input()
        let before = try XCTUnwrap(source.compositeMask(for: root))
        let drawing = try source.editingGraph(for: root, .remove(componentID: childA))
        XCTAssertNil(try drawing.compositeMask(for: root))
        XCTAssertEqual(try drawing.raster(for: root), try source.raster(for: b))
        XCTAssertEqual(try drawing.compositionParameters(for: root), before.components[1].composition)
        XCTAssertEqual(try drawing.nameData(for: root), before.components[1].nameData)
        let luma = try source.editingGraph(for: root, .remove(componentID: childB))
        XCTAssertEqual(try luma.cachedLumaMask(for: root)?.parameters, try source.cachedLumaMask(for: a)?.parameters)
        XCTAssertEqual(try luma.nameData(for: root), before.components[0].nameData)
        let three = try source.editingGraph(for: root, .add(sourceID: c))
        let two = try three.editingGraph(for: root, .remove(componentID: childB))
        XCTAssertEqual(try two.compositeMask(for: root)?.components.map(\.id), [childA, c])
        XCTAssertTrue(try two.nameData(for: root).isEmpty)
    }

    func testInvalidGraphEditsFailBeforePublishingAnything() throws {
        let source = try input()
        let bytes = source.serialized()
        for edit: NativeMaskArchive.GraphEdit in [
            .add(sourceID: root), .add(sourceID: childA), .remove(componentID: UUID()),
            .replace(componentID: childA, sourceID: childB), .replace(componentID: UUID(), sourceID: c)
        ] { XCTAssertThrowsError(try source.editingGraph(for: root, edit)) }
        XCTAssertThrowsError(try source.editingGraph(for: a, .remove(componentID: a)))
        XCTAssertThrowsError(try source.editingGraph(for: a, .add(sourceID: b), maximumPixels: 5))
        let one = try source.composingMask(UUID(), components: [.init(sourceID: b, id: UUID())])
        let oneRoot = try XCTUnwrap(one.masks.last)
        XCTAssertEqual(try one.editingGraph(for: oneRoot.id, .remove(componentID: oneRoot.submasks[0].id)).serialized(),
                       try one.isolatingMask(oneRoot.id).serialized())
        XCTAssertEqual(source.serialized(), bytes)
    }

    func testCompositionSetterCopiesRawRecordWithoutChangingCachesOrOtherRoots() throws {
        let source = try input()
        let bytes = source.serialized()
        var raw = try NativeMaskCompositionParameters(opacity: -0.0, mode: .intersect).data
        raw.replaceSubrange(1..<4, with: [0xab, 0xcd, 0xef])
        raw.replaceSubrange(12..<16, with: [0x12, 0x34, 0x56, 0x78])
        let parameters = try NativeMaskCompositionParameters(data: raw)
        let changed = try source.settingCompositionParameters(parameters, for: c)
        XCTAssertEqual(try changed.compositionParameters(for: c).data, raw)
        XCTAssertEqual(try changed.cachedLumaMask(for: c), try source.cachedLumaMask(for: c))
        XCTAssertEqual(try changed.isolatingMask(root).serialized(), try source.isolatingMask(root).serialized())
        XCTAssertEqual(try changed.settingCompositionParameters(parameters, for: c).serialized(), changed.serialized())
        XCTAssertThrowsError(try source.settingCompositionParameters(parameters, for: childA))
        XCTAssertThrowsError(try source.settingCompositionParameters(parameters, for: UUID()))
        XCTAssertEqual(source.serialized(), bytes)
    }

    private func input(incomingName: String? = nil) throws -> NativeMaskArchive {
        let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        var source = try NativeMaskArchive.cachedLumaMasks([.init(id: a,
            raster: .init(width: 3, height: 2, pixels: [161, 255, 255, 77, 255, 255]), parameters: parameters,
            nameData: JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": 7, "SubmaskName": "old", "keep": true]))])
        source = try source.settingDrawingMask(.init(id: b,
            raster: .init(width: 3, height: 2, pixels: Array(repeating: 64, count: 6)), nameData: Data("drawing metadata".utf8)))
        var raw = try NativeMaskCompositionParameters(opacity: 0.375, mode: .intersect).data
        raw.replaceSubrange(1..<4, with: [0x12, 0x34, 0x56])
        raw.replaceSubrange(12..<16, with: [7, 0, 0, 0])
        source = try source.composingMask(root, components: [
            .init(sourceID: a, id: childA, composition: NativeMaskCompositionParameters(data: raw)),
            .init(sourceID: b, id: childB, composition: NativeMaskCompositionParameters(mode: .subtract))
        ], nameData: JSONSerialization.data(withJSONObject: ["SelectedSubmaskIndex": 1, "rootSentinel": true]))
        var name: [String: Any] = ["incoming": true]
        if let incomingName { name["SubmaskName"] = incomingName }
        return try source.addingCachedLumaMask(.init(id: c,
            raster: .init(width: 3, height: 2, pixels: [1, 2, 3, 4, 5, 6]), parameters: parameters,
            nameData: JSONSerialization.data(withJSONObject: name)))
    }
}

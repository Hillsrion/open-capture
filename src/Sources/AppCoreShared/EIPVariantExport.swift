import CryptoKit
import DataCore
import Foundation
import ImageCore

/// A batch recipe produces one file for its selected variant. Capture its live
/// settings and mask bindings when the job is queued, before another edit can
/// change which roots its COS refers to.
struct EIPVariantExport {
    struct LocalSlot {
        let index: Int
        let name: String?
        let maskID: String?
    }

    private struct Layer {
        let name: String
        let maskID: String?
        let previousMaskID: String?
        let fields: [String: String]
        let nativeFields: NativeLocalAdjustments.Fields?
        let changedKeys: Set<String>
        let previousSlot: LocalSlot?
    }

    private let uuid: String
    private let engine: Int?
    private let global: [String: String]
    private let scalarAdjustments: NativeScalarAdjustments?
    private let profile: Result<LCCAdjustment?, Error>
    private let locals: [Layer]
    private let previousLocalCount: Int
    private let rawWidth: Int?
    private let rawHeight: Int?
    private let documentURL: URL?
    private let documentType: Int?
    private let imageRow: [String: Any]
    private let isOnlyVariant: Bool

    init?(variant: VariantBase, maskBindings: [String: String] = [:], localSlots: [Int64: LocalSlot] = [:],
          localAdjustmentKeys: [String: Set<String>] = [:]) {
        guard let model = variant.mcVariant, let image = variant.image else { return nil }
        uuid = Self.nativeUUID(variant.variantUUID)
        isOnlyVariant = image.variants.count == 1 && image.variants.first === variant
        let data = DataCoreManager.shared
        let storedVariant = variant.hasLoadedPersistedLayers ? try? data.reader().fetchVariantRow(uuid: variant.variantUUID) : nil
        let storedImage = variant.hasLoadedPersistedLayers ? try? data.reader().fetchImageSettings(uuid: image.imageUUID) : nil
        let isOwned = storedVariant?["ZIMAGE"] as? Int == storedImage?["Z_PK"] as? Int && storedImage?["Z_PK"] != nil
        engine = isOwned ? storedVariant?["ZPROCESSINGENGINE"] as? Int : nil
        documentURL = isOwned ? data.documentURL : nil
        documentType = isOwned ? data.documentType.map(Int.init) : nil
        imageRow = (isOwned ? storedImage : nil) ?? image.mcImage?.settings ?? [:]
        rawWidth = imageRow["ZWIDTH"] as? Int
        rawHeight = imageRow["ZHEIGHT"] as? Int

        var properties = model.properties
        properties["ZBASIC_RATING"] = variant.rating
        properties["ZCOLOR_TAG_INDEX"] = variant.colorTag.rawValue
        global = Self.fields(properties, includeMetadata: true)
        scalarAdjustments = variant.nativeScalarAdjustments
        profile = Result { try LCCAdjustment.current(on: variant) }
        previousLocalCount = localSlots.count
        locals = variant.layers.filter { $0.type != .background }.map { layer in
            var fields = Self.fields(layer.mcLayer?.properties ?? [:], includeMetadata: false)
            fields["Name"] = layer.name
            fields["Enabled"] = layer.isVisible ? "1" : "0"
            fields["Opacity"] = String(Double(layer.opacity) * 100)
            let mask = maskBindings[layer.id] ?? layer.maskUUID
            fields["MaskUUID"] = mask
            fields["LayerSelectPoint"] = layer.layerSelectPoint.map { "\($0.x);\($0.y)" }
            let rowID = variant.savedLocalAdjustments[layer.id]?.rowID
            return Layer(name: layer.name, maskID: mask, previousMaskID: layer.maskUUID, fields: fields,
                         nativeFields: layer.nativeLocalAdjustments, changedKeys: localAdjustmentKeys[layer.id] ?? [],
                         previousSlot: rowID.flatMap { localSlots[$0] })
        }
    }

    private static func nativeUUID(_ id: String) -> String {
        if let uuid = UUID(uuidString: id) { return uuid.uuidString }
        // Old reconstructed rows sometimes used non-UUID identifiers. Keep the
        // exported native identity stable across saves of that same row.
        let b = Array(SHA256.hash(data: Data(id.utf8)).prefix(16))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], (b[6] & 15) | 128, b[7],
                           (b[8] & 63) | 128, b[9], b[10], b[11], b[12], b[13], b[14], b[15])).uuidString
    }

    func write(original: URL, to output: URL, iccURL: URL?) throws {
        let lcc = try profile.get()
        let manager = EIPManager.shared
        let packed = original.pathExtension.lowercased() == "eip"
        let adjacent = packed ? nil : try manager.sourceAdjustmentURLs(at: original)
        let prior = packed ? try manager.adjustmentData(at: original, kind: .settings)
            : try adjacent?.settings.flatMap { try NativeImageSettings.readSettingsData(at: $0) }
        let settings = try settingsData(prior: prior)
        let referenced = locals.compactMap(\.maskID)
        var mask: Data?
        if !referenced.isEmpty {
            if let documentURL {
                let location = try PersistedMaskLoader.location(imageRow: imageRow, originalURL: original,
                                                                databaseURL: documentURL, documentType: documentType,
                                                                requiresMask: true)
                mask = try PersistedMaskLoader.read(location)
            } else if packed {
                mask = try manager.adjustmentData(at: original, kind: .mask)
            } else if let url = adjacent?.mask {
                mask = try PersistedMaskLoader.read(url)
            }
            guard let mask else { throw PersistedMaskLoader.Failure.missingArchive }
            let ids = Set(try NativeMaskArchive(data: mask).masks.map(\.id))
            for binding in referenced {
                guard let id = UUID(uuidString: binding), ids.contains(id) else {
                    throw EIPError.invalidInput("No mask root for \(binding) in the selected variant's archive")
                }
            }
        }
        if packed {
            try manager.exportPackage(at: original, to: output, settings: settings, mask: mask, lcc: lcc)
        } else {
            try manager.packSource(at: original, outputURL: output, settingsData: settings, maskData: mask, iccURL: iccURL, lcc: lcc)
        }
    }

    func settingsData(prior: Data?, preservingOtherVariants: Bool = false,
                      previousAdjustments: NativeScalarAdjustments? = nil) throws -> Data {
        let document = prior.flatMap { try? XMLDocument(data: $0, options: [.nodeLoadExternalEntitiesNever]) }
        let source = document?.dtd == nil && document?.rootElement()?.name == "IMG" ? document?.rootElement() : nil
        if preservingOtherVariants, prior != nil, source == nil {
            throw EIPError.invalidInput("Cannot update an unreadable working COS file")
        }
        let originals = source?.elements(forName: "VAR") ?? []
        let original = originals.first { NativeImageSettings.entries(in: $0)["UUID"]?.caseInsensitiveCompare(uuid) == .orderedSame }
            ?? (isOnlyVariant && originals.count == 1 ? originals.first : nil)
        let root = XMLElement(name: "IMG")
        var header: [String: String] = [:]
        if NativeImageSettings.entries(in: source)["Version"] == nil { header["Version"] = "1530" }
        if let rawWidth, rawWidth > 0 { header["Width"] = String(rawWidth) }
        if let rawHeight, rawHeight > 0 { header["Height"] = String(rawHeight) }

        let variant = (original?.copy() as? XMLElement) ?? XMLElement(name: "VAR")
        // ImageCore.latestProcessingEngine returns 1300 on the 16.7 binary.
        let nativeEngine = engine.map(String.init) ?? original?.attribute(forName: "Engine")?.stringValue ?? "1300"
        variant.removeAttribute(forName: "Engine")
        variant.addAttribute(XMLNode.attribute(withName: "Engine", stringValue: nativeEngine) as! XMLNode)
        Self.update(variant, with: ["UUID": uuid])
        if variant.elements(forName: "DL").isEmpty { variant.addChild(XMLElement(name: "DL")) }
        if original == nil, let defaults = scalarAdjustments?.defaults.fields {
            var keys = LensAdjustment.nativeKeys.union(["WhiteBalance"])
            if defaults["LensGeoAbr"] != nil { keys.formUnion(["Rotation", "Flip"]) }
            Self.update(variant.elements(forName: "DL")[0], with: defaults.filter { keys.contains($0.key) })
        }
        let adjustment = variant.elements(forName: "AL").first ?? XMLElement(name: "AL")
        if adjustment.parent == nil { variant.addChild(adjustment) }
        if !preservingOtherVariants || original == nil {
            let styles = variant.elements(forName: "SL")
            // The archive may have changed since queueing. Never borrow a
            // later profile for a job captured before LCC was enabled.
            if !preservingOtherVariants, scalarAdjustments != nil, global["LccID"] == nil {
                for layer in variant.elements(forName: "DL") + [adjustment] + styles {
                    Self.removeEntries(LCCAdjustment.nativeKeys, from: layer)
                }
            }
            let effective = (variant.elements(forName: "DL") + [adjustment] + styles).reduce(into: [String: String]()) { result, layer in
                result.merge(NativeImageSettings.entries(in: layer), uniquingKeysWith: { _, latest in latest })
            }
            var changes = global.filter { key, value in
                guard let prior = effective[key] else { return true }
                if let a = Double(prior), let b = Double(value) { return a != b }
                return prior != value
            }
            // ModelCore edits the last style that supplies a key and keeps
            // the values in earlier styles and AL available for later use.
            for style in styles.reversed() {
                var styleChanges: [String: String] = [:]
                for key in NativeImageSettings.entries(in: style).keys {
                    styleChanges[key] = changes.removeValue(forKey: key)
                }
                if !styleChanges.isEmpty {
                    styleChanges["StyleModified"] = "1"
                    Self.update(style, with: styleChanges)
                }
            }
            Self.update(adjustment, with: changes)
        }
        if let previousAdjustments, let scalarAdjustments {
            try Self.apply(scalarAdjustments, previous: previousAdjustments, to: variant, hadOriginal: original != nil)
        }

        let priorLocals = variant.elements(forName: "LA")
        var unused = Array(priorLocals.enumerated())
        unused.forEach { $0.element.detach() }
        func matches(_ slot: LocalSlot, _ element: XMLElement) -> Bool {
            let values = NativeImageSettings.entries(in: element)
            return values["Name"] == slot.name && values["MaskUUID"]?.lowercased() == slot.maskID?.lowercased()
        }
        func matchedSlots(reversed: Bool) -> [Int: Int] {
            guard priorLocals.count == previousLocalCount else { return [:] }
            return locals.compactMap(\.previousSlot).reduce(into: [:]) { result, slot in
                let offset = reversed ? previousLocalCount - 1 - slot.index : slot.index
                if priorLocals.indices.contains(offset), matches(slot, priorLocals[offset]) {
                    result[slot.index] = offset
                }
            }
        }
        // Prefer native order when the identities cannot distinguish it.
        // Recognize older OpenC1 settings that wrote the SQL order directly.
        let nativeSlots = matchedSlots(reversed: true)
        let legacySlots = matchedSlots(reversed: false)
        let sourceSlots = legacySlots.count > nativeSlots.count ? legacySlots : nativeSlots
        let reserved = Set(sourceSlots.values)
        for layer in locals.reversed() {
            let offset = layer.previousSlot.flatMap { sourceSlots[$0.index] }
            let exact = offset.flatMap { expected in unused.firstIndex { $0.offset == expected } }
            let candidates = unused.indices.filter { !reserved.contains(unused[$0].offset) || unused[$0].offset == offset }
            let sameID = candidates.filter { index in
                guard let id = layer.previousMaskID,
                      let previous = NativeImageSettings.entries(in: unused[index].element)["MaskUUID"] else { return false }
                return previous.caseInsensitiveCompare(id) == .orderedSame
            }
            let sameName = candidates.filter { NativeImageSettings.entries(in: unused[$0].element)["Name"] == layer.name }
            let sameIdentity = sameName.first { candidate in
                let mask = NativeImageSettings.entries(in: unused[candidate].element)["MaskUUID"]
                return mask?.lowercased() == layer.previousMaskID?.lowercased()
            }
            let index = exact ?? sameIdentity ?? (sameID.count == 1 ? sameID.first : nil) ?? (sameName.count == 1 ? sameName.first : nil)
            let element = index.map { unused.remove(at: $0).element } ?? XMLElement(name: "LA")
            Self.removeEntries(["MaskUUID", "LayerSelectPoint"], from: element)
            var fields = layer.fields
            if let native = layer.nativeFields {
                let keys = Set(NativeLocalAdjustments.columns.keys)
                // Preview controls can populate numeric defaults in MCAdjLayer.
                // Only the tracked native values participate in this write.
                fields = fields.filter { NativeScalarAdjustments.columns[$0.key] == nil }
                let replacing = index == nil || !preservingOtherVariants ? keys : layer.changedKeys
                Self.removeEntries(replacing, from: element)
                fields.merge(native.filter { replacing.contains($0.key) }) { _, saved in saved }
            }
            Self.update(element, with: fields)
            let retouchingIndex = variant.elements(forName: "RLS").first?.index ?? variant.childCount
            variant.insertChild(element, at: retouchingIndex)
        }
        for node in source?.children ?? [] {
            if node.name == "VAR" {
                guard preservingOtherVariants else { continue }
                if node.index == original?.index {
                    root.addChild(variant)
                    continue
                }
            }
            if let copy = node.copy() as? XMLNode { root.addChild(copy) }
        }
        if variant.parent == nil { root.addChild(variant) }
        // Header fields belong ahead of the ordered variant list.
        for key in header.keys.sorted().reversed() {
            if let entry = root.elements(forName: "E").first(where: { $0.attribute(forName: "K")?.stringValue == key }) {
                entry.detach()
            }
            let entry = XMLElement(name: "E")
            entry.setAttributesWith(["K": key, "V": header[key]!])
            root.insertChild(entry, at: 0)
        }
        let output = XMLDocument(rootElement: root)
        output.version = "1.0"
        output.characterEncoding = "UTF-8"
        return output.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
    }

    private static func apply(_ state: NativeScalarAdjustments, previous: NativeScalarAdjustments,
                              to variant: XMLElement, hadOriginal: Bool) throws {
        let adjustment = variant.elements(forName: "AL")[0]
        if !hadOriginal {
            update(variant.elements(forName: "DL")[0], with: state.defaults.fields)
            removeEntries(Set(NativeScalarAdjustments.storedColumns.keys), from: adjustment)
        }
        func apply(_ layer: NativeScalarAdjustments.Layer, replacing old: NativeScalarAdjustments.Layer,
                   in element: XMLElement, full: Bool) {
            let keys = Set(layer.fields.keys).union(old.fields.keys).filter {
                full || !NativeScalarAdjustments.equal(layer.fields[$0], old.fields[$0])
            }
            removeEntries(keys, from: element)
            update(element, with: layer.fields.filter { keys.contains($0.key) })
        }
        apply(state.adjustments, replacing: previous.adjustments, in: adjustment, full: !hadOriginal)
        let elements = variant.elements(forName: "SL")
        for (index, pair) in zip(state.styles, previous.styles).enumerated() {
            let (layer, old) = pair
            guard !hadOriginal || layer.fields != old.fields else { continue }
            let element: XMLElement
            if hadOriginal {
                let existing: XMLElement?
                if let id = layer.styleID {
                    existing = elements.first {
                        NativeImageSettings.entries(in: $0)["UUID"]?.caseInsensitiveCompare(id) == .orderedSame
                    }
                } else {
                    existing = elements.indices.contains(index) && elements.count == state.styles.count ? elements[index] : nil
                }
                guard let existing else { throw EIPError.invalidInput("The working COS contains a different style stack") }
                element = existing
            } else {
                element = XMLElement(name: "SL")
                if let id = layer.styleID { update(element, with: ["UUID": id]) }
                if let source = layer.styleSource { update(element, with: ["StyleSource": source]) }
                variant.insertChild(element, at: adjustment.index + index + 1)
            }
            apply(layer, replacing: old, in: element, full: !hadOriginal)
        }
    }

    private static func fields(_ properties: [String: Any], includeMetadata: Bool) -> [String: String] {
        var values = properties
        for (ui, native) in nativeLayerColumnsByToolKey {
            if let value = properties[ui] { values[native] = value }
        }
        let native = NativeImageSettings.numericKeys.union(NativeImageSettings.textKeys)
        var result: [String: String] = [:]
        for key in native {
            let column = NativeScalarAdjustments.storedColumns[key] ?? "Z" + key.uppercased()
            if let value = scalar(values[column]) { result[key] = value }
        }
        for (key, column) in NativeImageSettings.numericAliases {
            if let value = scalar(values[column]) { result[key] = value }
        }
        if includeMetadata {
            for key in MOVariant.metadataKeys {
                if let value = scalar(values["Z" + key.uppercased()]) {
                    let name = metadataSpelling[key] ?? key.split(separator: "_")
                        .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "_")
                    result[name] = value
                }
            }
        }
        return result
    }

    // Capitalization in the ModelCoreCommon settings-key table.
    private static let metadataSpelling = [
        "contact_creatorstitle": "Contact_CreatorsTitle", "content_descriptionwriter": "Content_DescriptionWriter",
        "content_supplementalcategories": "Content_SupplementalCategories", "getty_originalfilename": "Getty_OriginalFilename",
        "getty_parentmeid": "Getty_ParentMEID", "image_datecreated": "Image_DateCreated",
        "image_intellectualgenre": "Image_IntellectualGenre", "image_isocountrycode": "Image_ISOCountryCode",
        "status_copyrightnotice": "Status_CopyrightNotice", "status_jobidentifier": "Status_JobIdentifier",
        "status_usageterms": "Status_UsageTerms"
    ]

    private static func scalar(_ value: Any?) -> String? {
        if let number = value as? NSNumber, number.doubleValue.isFinite { return number.stringValue }
        return value as? String
    }

    private static func update(_ layer: XMLElement, with fields: [String: String]) {
        removeEntries(Set(fields.keys), from: layer)
        for key in fields.keys.sorted() {
            let entry = XMLElement(name: "E")
            entry.setAttributesWith(["K": key, "V": fields[key]!])
            layer.addChild(entry)
        }
    }

    private static func removeEntries(_ keys: Set<String>, from layer: XMLElement) {
        for entry in layer.elements(forName: "E") {
            if let key = entry.attribute(forName: "K")?.stringValue, keys.contains(key) { entry.detach() }
        }
    }
}

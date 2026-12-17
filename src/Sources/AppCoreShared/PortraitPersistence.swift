import CryptoKit
import DataCore
import Foundation

/// OpenC1's own portrait data. The measured in-memory face dictionaries are
/// not a verified native COS or SQLite schema. Never synthesize native rows
/// or mask UUIDs from the detector preview.
struct PortraitPersistence {
    typealias Detection = CORetouchFaceDetectionManager
    typealias Keys = Detection.SettingsKeys
    private static let maximum = 2 * 1024 * 1024
    private static let columns = Keys.FaceRecord.variantKeysByColumn
    private static let flags = Set([Keys.includeNeckInBlemishRemoval, Keys.includeNeckInSkinEvening])

    struct Record: Codable, Equatable {
        let rect: CGRect
        let ratio: Double?
        let geometry: Data?
        let hidden: Bool?
        let overrides: [String: Double]
    }

    struct State: Codable, Equatable {
        let version: Int
        let variant: String
        let group: [String: Double]
        let records: [Record]

        init(_ variant: VariantBase) {
            version = 1
            self.variant = variant.variantUUID
            let model = variant.mcVariant
            var values: [String: Double] = [:]
            for key in columns.values {
                values[key] = (model?.objectForKey(key) as? NSNumber)?.doubleValue
            }
            group = values
            let rows = Keys.records(in: model) ?? []
            records = rows.compactMap { row in
                guard let rect = row[Keys.face] as? CGRect else { return nil }
                var overrides: [String: Double] = [:]
                for key in columns.keys { overrides[key] = (row[key] as? NSNumber)?.doubleValue }
                return Record(rect: rect, ratio: (row[Keys.faceSizeRatio] as? NSNumber)?.doubleValue,
                              geometry: row[Detection.Geometry.key] as? Data,
                              hidden: (row[Keys.hidden] as? Bool) == true ? true : nil, overrides: overrides)
            }
        }

        func validate(for id: String) throws {
            guard version == 1, variant == id, records.count <= 32,
                  Set(group.keys).isSubset(of: Set(columns.values)),
                  group.values.allSatisfy({ $0.isFinite && abs($0) <= 100 }) else { throw Failure.invalid }
            for record in records {
                guard !record.rect.isEmpty, record.rect.width > 0, record.rect.height > 0,
                      CGRect(x: -1, y: -1, width: 3, height: 3).contains(record.rect),
                      Set(record.overrides.keys).isSubset(of: Set(columns.keys)),
                      record.overrides.values.allSatisfy({ $0.isFinite && abs($0) <= 100 }) else { throw Failure.invalid }
                if let data = record.geometry {
                    let geometry = try JSONDecoder().decode(Detection.Geometry.self, from: data)
                    let face = geometry.landmarks
                    if let regions = face.regions, regions.decoded(for: geometry.imageSize) == nil {
                        throw Failure.invalid
                    }
                    let extras = [face.head, face.mouthLeft, face.mouthRight].compactMap { $0 }
                    let points = [face.leftEye, face.rightEye, face.nose, face.mouth] + face.blemishes + extras
                    guard (1...8).contains(geometry.exifOrientation), face.faceRect == record.rect,
                          (0...1).contains(face.confidence ?? 0),
                          (face.sizeRatio ?? 0) >= 0, (face.sizeRatio ?? 0).isFinite,
                          points.allSatisfy({ abs($0.x) <= 2 && abs($0.y) <= 2 }),
                          geometry.imageSize.width >= 1, geometry.imageSize.height >= 1,
                          max(geometry.imageSize.width, geometry.imageSize.height) <= 100_000 else { throw Failure.invalid }
                }
            }
        }

        func apply(to model: MCVariant) {
            func typed(_ key: String, _ amount: Double) -> Any {
                if flags.contains(key) { return amount != 0 }
                return amount
            }
            for (key, value) in group { model.setObject(typed(key, value), forKey: key) }
            guard !records.isEmpty else { return }
            let rows: [[String: Any]] = records.map { item in
                var row: [String: Any] = [Keys.face: item.rect]
                row[Keys.faceSizeRatio] = item.ratio
                row[Detection.Geometry.key] = item.geometry
                if item.hidden == true { row[Keys.hidden] = true }
                for (column, value) in item.overrides {
                    if let key = columns[column] { row[column] = typed(key, value) }
                }
                return row
            }
            model.setObject(rows, forKey: Keys.retouchingLayers)
        }
    }

    private enum Failure: LocalizedError {
        case invalid, conflict
        var errorDescription: String? {
            switch self {
            case .invalid: return "The OpenC1 portrait data is incomplete or unsupported."
            case .conflict: return "The portrait data changed on disk. Reopen the document before editing faces."
            }
        }
    }

    private let databaseURL: URL
    private let location: PersistedMaskLoader.Location
    private var bytes: Data?
    private var state: State
    private var unreadable = false

    init(variant: VariantBase, databaseURL: URL) {
        self.databaseURL = databaseURL.standardizedFileURL
        let id = SHA256.hash(data: Data(variant.variantUUID.utf8)).map { String(format: "%02x", $0) }.joined()
        let root = databaseURL.deletingLastPathComponent()
        let path = ".\(databaseURL.lastPathComponent).OpenC1/Portraits/\(id).json"
        location = .init(rootURL: root, relativePath: path)
        state = State(variant)
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path),
              let model = variant.mcVariant else { return }
        do {
            let file = try NativeMaskFileUpdate(location: location, maximumSize: Self.maximum)
            guard let data = file.originalBytes else { throw Failure.conflict }
            let saved = try JSONDecoder().decode(State.self, from: data)
            try saved.validate(for: variant.variantUUID)
            saved.apply(to: model)
            state = saved
            bytes = data
        } catch {
            // An unsupported companion must not take the entire Browser offline.
            unreadable = true
            variant.portraitLoadingError = error.localizedDescription
        }
    }

    func changed(on variant: VariantBase) -> Bool { State(variant) != state }

    mutating func stage(_ variant: VariantBase) throws -> NativeMaskFileUpdate? {
        let next = State(variant)
        guard next != state else { return nil }
        guard !unreadable, databaseURL == DataCoreManager.shared.documentURL?.standardizedFileURL else {
            throw Failure.conflict
        }
        try next.validate(for: variant.variantUUID)
        let file = try NativeMaskFileUpdate(location: location, maximumSize: Self.maximum)
        guard file.originalBytes == bytes else { throw Failure.conflict }
        let data = try JSONEncoder().encode(next)
        guard data.count <= Self.maximum else { throw Failure.invalid }
        try file.stage(data)
        state = next
        bytes = data
        return file
    }
}

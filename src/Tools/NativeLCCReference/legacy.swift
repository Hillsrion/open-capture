import DataCore
import Foundation
@testable import AppCoreShared
@testable import ImageCore

/// Two one-variant EOS R originals referenced by a closed 16.1 session.
/// Read only the supplied copies and perform all edits on another private copy.
@main struct LegacyLCC {
    enum Check: Error { case input, binding, hydration, archive, registration, failedUndo }
    static func main() {
        do { try run() } catch { print("Failure", error); exit(1) }
    }
    static func run() throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard files.count == 5 else { throw Check.input }
        let work = fm.temporaryDirectory.appendingPathComponent("OpenC1-legacy-" + UUID().uuidString)
        let capture = work.appendingPathComponent("Capture")
        let older = capture.appendingPathComponent("CaptureOne/Settings153")
        let database = work.appendingPathComponent("Legacy.cosessiondb")
        let manager = DataCoreManager.shared
        try fm.createDirectory(at: older, withIntermediateDirectories: true)
        defer { manager.closeDatabase(); try? fm.removeItem(at: work) }
        COWorkspaceManager.persistenceDirectoryOverride = work.appendingPathComponent("Workspace")
        func copy(_ file: URL, to destination: URL) throws {
            let attributes = try fm.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw Check.input }
            try fm.copyItem(at: file, to: destination)
        }
        let companions = ["-wal", "-journal"].map { files[0].path + $0 }
        guard !companions.contains(where: fm.fileExists(atPath:)) else { throw Check.input }
        try copy(files[0], to: database)
        let inputs = [(files[1], files[2], "first"), (files[3], files[4], "second")]
        var references = [String: (URL, URL, LCCAdjustment)]()
        for (frame, calibration, key) in inputs {
            guard frame.pathExtension.lowercased() == "cr3", calibration.pathExtension.lowercased() == "lcc" else {
                throw Check.input
            }
            let name = frame.lastPathComponent
            let settings = frame.deletingLastPathComponent().appendingPathComponent("CaptureOne/Settings153/" + name + ".cos")
            try copy(frame, to: capture.appendingPathComponent(name))
            try copy(settings, to: older.appendingPathComponent(name + ".cos"))
            let bytes = try Data(contentsOf: calibration)
            let profile = try LCCAdjustment(id: key, displayName: "Studio " + key, data: bytes, color: key == "first",
                                            uniform: true, amount: key == "first" ? 25 : 100)
            references[name] = (frame, settings, profile)
        }
        try manager.openDatabase(at: database)
        let rows = try manager.reader().fetchImageRows()
        print("rows", rows.count)
        for (name, input) in references.sorted(by: { $0.key < $1.key }) {
            let (frame, settings, profile) = input
            let matches = rows.filter { $0["ZIMAGEFILENAME"] as? String == name }
            guard matches.count == 1, let uuid = matches.first?["ZIMAGEUUID"] as? String else { throw Check.input }
            let original = capture.appendingPathComponent(name)
            func load() throws -> (ImageBase, VariantBase) {
                guard let image = try DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: database, context: nil,
                                                                     imageUUID: uuid).first,
                      let bound = image.maskingImageURL,
                      bound.resolvingSymlinksInPath() == original.resolvingSymlinksInPath(),
                      let variant = image.variants.first, image.variants.count == 1 else { throw Check.binding }
                return (image, variant)
            }
            let start = Date()
            let (image, variant) = try load()
            defer { withExtendedLifetime(image) {} }
            guard try LCCAdjustment.current(on: variant) == nil else { throw Check.input }
            try LCCAdjustment.apply(profile, to: variant)
            print("applied", profile.id, Int(-start.timeIntervalSinceNow * 1000), "ms")
            let undo = COUndoRedoManager.shared
            undo.undo(for: variant)
            guard try LCCAdjustment.current(on: variant) == nil else { throw Check.failedUndo }
            undo.redo(for: variant)
            guard try LCCAdjustment.current(on: variant) == profile else { throw Check.failedUndo }
            manager.closeDatabase()
            try manager.openDatabase(at: database)
            let after = try load()
            guard try LCCAdjustment.current(on: after.1) == profile else { throw Check.hydration }
            guard let entry = try manager.reader().lccRegistration(name: profile.id), entry.displayName == profile.displayName,
                  entry.hash == CatalogExportProfiles.lccRegistrationHash(profileData: profile.data) else { throw Check.registration }
            guard let records = try NativeImageSettings.read(for: original)?.variants,
                  records.count == 1, records[0].adjustments["ZLENSLCC"] as? String == profile.id,
                  records[0].adjustments["ZLENSLCCBITMAPHASH"] as? String == profile.bitmapHash else { throw Check.archive }
            let packed = work.appendingPathComponent(profile.id + ".EIP")
            guard let recipe = EIPVariantExport(variant: after.1) else { throw Check.archive }
            try recipe.write(original: original, to: packed, iccURL: nil)
            let directory = try EIPZIPDirectory(url: packed)
            guard try EIPManager.shared.lccData(id: profile.id, in: directory) == profile.data,
                  try directory.contents(of: directory.original(), maximumSize: 64 * 1024 * 1024) == Data(contentsOf: original),
                  try Data(contentsOf: older.appendingPathComponent(name + ".cos")) == Data(contentsOf: settings),
                  try Data(contentsOf: original) == Data(contentsOf: frame) else {
                throw Check.archive
            }
            print("PASS", profile.id, "history, reopen, two hashes, EIP, RAW and legacy COS")
        }
    }
}

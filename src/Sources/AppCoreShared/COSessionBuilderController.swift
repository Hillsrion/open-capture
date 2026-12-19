import Foundation
import Combine

/// System folders are independent of the optional hierarchy inside Capture.
public final class COSessionBuilderController: ObservableObject {
    public enum CreationMode: Int { case manual, automated }

    @Published public var sessionName = "Untitled Session"
    @Published public var location = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
    @Published public var captureFolder = "Capture"
    @Published public var selectsFolder = "Selects"
    @Published public var outputFolder = "Output"
    @Published public var trashFolder = "Trash"
    @Published public var autoFavorite = false

    @Published public var addCaptureFolders = false
    @Published public var mode: CreationMode = .manual
    @Published public var folderList = ""
    @Published public var delimiter = COFolderTemplateService.Delimiter.newLine
    @Published public var folders = COFolderTemplateService.Series(format: "[Session Name]_[2 Digit Counter]")
    @Published public var addSubfolders = false
    @Published public var subfolders = COFolderTemplateService.Series(format: "Look_[2 Digit Counter]")

    private let templateService = COFolderTemplateService()
    private let scaffolder = COFileSystemScaffolder()
    private let evaluator = TokenEvaluator()

    public init(location: URL? = nil) {
        if let location { self.location = location }
    }

    // Zi2cas6MEA4 02:23–02:39. The generated list becomes editable in Manual.
    public func selectMethod(_ method: CreationMode) throws {
        if mode == .automated && method == .manual {
            folderList = try capturePaths().joined(separator: "\n")
            delimiter = .newLine
        }
        mode = method
    }

    public func capturePaths() throws -> [String] {
        switch mode {
        case .manual:
            return templateService.parseDelimitedList(folderList, delimiter: delimiter)
        case .automated:
            return try templateService.generate(folders, children: addSubfolders ? subfolders : nil,
                                                sessionName: sessionName)
        }
    }

    public var previewPaths: [String] {
        templateService.expandHierarchy((try? capturePaths()) ?? [])
    }

    public func createSession() throws -> URL {
        let context = TokenEvaluator.Context(imageName: "Image", date: Date(), sequence: 1, jobName: sessionName)
        var roles = COFileSystemScaffolder.Folders()
        roles.capture = evaluator.evaluate(format: captureFolder, context: context)
        roles.selects = evaluator.evaluate(format: selectsFolder, context: context)
        roles.output = evaluator.evaluate(format: outputFolder, context: context)
        roles.trash = evaluator.evaluate(format: trashFolder, context: context)
        let additional = addCaptureFolders ? try capturePaths() : []
        return try scaffolder.createSessionScaffold(at: location, sessionName: sessionName,
                                                    subfolders: additional.map { roles.capture + "/" + $0 },
                                                    roles: roles, autoFavorite: autoFavorite)
    }
}

import Foundation
import ImageCore
import DataCore

/// Represents a single export operation in the queue.
/// Based on _TtC12AppCoreShared8BatchJob metadata.
public class BatchJob: BaseObject, Identifiable {
    public let variant: VariantBase
    public let recipe: OutputRecipe
    public let destinationPath: String
    public let processSettings: IC_ProcessSettings
    public let exportSettings: IC_ExportSettings
    fileprivate let packsAsEIP: Bool
    fileprivate let eipVariant: EIPVariantExport?
    
    public enum Status: Int {
        case pending = 0
        case processing = 1
        case completed = 2
        case failed = 3
        case aborted = 4
    }
    
    @Published public var status: Status = .pending
    @Published public var progress: Double = 0.0
    @Published public var errorDescription: String?
    public let dateAddedToQueue = Date()
    public var startTime: Date?
    public var dateLastProcessed: Date?
    public var completionBlock: ((BatchJob) -> Void)?

    private let stateLock = NSLock()
    private var abortedStorage = false

    public var aborted: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return abortedStorage
    }
    
    public init(
        variant: VariantBase,
        recipe: OutputRecipe,
        destinationPath: String,
        processSettings: IC_ProcessSettings,
        exportSettings: IC_ExportSettings,
        context: ObjectContext
    ) {
        self.variant = variant
        self.recipe = recipe
        self.destinationPath = destinationPath
        self.processSettings = processSettings
        self.exportSettings = exportSettings
        let packsAsEIP = recipe.packAsEIP
        self.packsAsEIP = packsAsEIP
        self.eipVariant = packsAsEIP ? EIPVariantExport(variant: variant) : nil
        super.init(managedObjectContext: context)
    }

    public func abort() {
        stateLock.lock()
        abortedStorage = true
        stateLock.unlock()
    }
}

/// Manages the queue of BatchJobs.
/// Based on _TtC12AppCoreShared10BatchQueue.
public class BatchQueue: ObservableObject {
    @Published public var pendingJobs: [BatchJob] = []
    @Published public var completedJobs: [BatchJob] = []
    @Published public var activeJob: BatchJob?
    @Published public private(set) var isPaused = false
    
    private let namingService = ExportNaming()
    private let translator = ExportTranslator()
    private let fileWriter = ExportFileWriter()
    
    public init() {}
    
    @discardableResult
    public func addJob(
        variant: VariantBase,
        recipe: OutputRecipe,
        outputFolder: URL,
        completion: ((BatchJob) -> Void)? = nil
    ) -> BatchJob {
        // Evaluate naming
        let sequenceIndex = pendingJobs.count + completedJobs.count + (activeJob == nil ? 1 : 2)
        let evaluatedName = namingService.evaluate(
            format: recipe.fileNameTokens,
            for: variant,
            sequenceIndex: sequenceIndex,
            recipe: recipe
        )
        let fileName = sanitizedFileName(evaluatedName)
        let formatExt = recipe.packAsEIP ? "eip" : recipe.preferredFileExtension
        let subfolder = resolveSubfolderTokens(recipe.outputSubfolder, variant: variant, recipe: recipe)
        let folderURL = subfolder.isEmpty ? outputFolder : outputFolder.appendingPathComponent(subfolder)
        let requestedURL = folderURL.appendingPathComponent("\(fileName).\(formatExt)")
        let fullPath = availableDestination(for: requestedURL).path
        let translated = translator.translate(variant: variant, recipe: recipe)

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        } catch {
            let ctx = variant.managedObjectContext ?? ObjectContext()
            let job = BatchJob(
                variant: variant,
                recipe: recipe,
                destinationPath: fullPath,
                processSettings: translated.0,
                exportSettings: translated.1,
                context: ctx
            )
            job.completionBlock = completion
            job.status = .failed
            job.errorDescription = error.localizedDescription
            completedJobs.append(job)
            return job
        }
        
        let ctx = variant.managedObjectContext ?? ObjectContext()
        let job = BatchJob(
            variant: variant,
            recipe: recipe,
            destinationPath: fullPath,
            processSettings: translated.0,
            exportSettings: translated.1,
            context: ctx
        )
        job.completionBlock = completion
        pendingJobs.append(job)
        
        // Auto-start if not busy
        if activeJob == nil {
            processNext()
        }
        return job
    }

    public func stopAll() {
        for job in pendingJobs {
            job.abort()
            job.status = .aborted
            job.dateLastProcessed = Date()
            completedJobs.append(job)
            job.completionBlock?(job)
        }
        pendingJobs.removeAll()
        activeJob?.abort()
    }

    public func pause() {
        isPaused = true
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = false
        if activeJob == nil { processNext() }
    }

    @discardableResult
    public func retry(_ job: BatchJob, completion: ((BatchJob) -> Void)? = nil) -> BatchJob {
        let folder = URL(fileURLWithPath: job.destinationPath).deletingLastPathComponent()
        return addJob(
            variant: job.variant,
            recipe: job.recipe,
            outputFolder: folder,
            completion: completion
        )
    }

    public func clearCompleted() {
        completedJobs.removeAll()
    }
    
    private func processNext() {
        guard !isPaused else {
            activeJob = nil
            return
        }
        guard !pendingJobs.isEmpty else {
            activeJob = nil
            return
        }
        
        let job = pendingJobs.removeFirst()
        activeJob = job
        job.status = .processing
        job.startTime = Date()
        job.progress = 0.05
        
        DispatchQueue.global().async {
            var result: Result<URL, Error>
            if job.aborted {
                result = .failure(BatchQueueError.aborted)
            } else if job.packsAsEIP {
                result = Result { try self.performEIPPacking(for: job) }
            } else if let imagePath = job.variant.image?.path {
                result = Result {
                    try self.fileWriter.write(
                        sourceURL: URL(fileURLWithPath: imagePath),
                        processSettings: job.processSettings,
                        exportSettings: job.exportSettings,
                        destinationURL: URL(fileURLWithPath: job.destinationPath)
                    )
                }
            } else {
                result = .failure(BatchQueueError.missingSource)
            }

            DispatchQueue.main.async {
                job.dateLastProcessed = Date()
                if job.aborted {
                    job.status = .aborted
                    job.errorDescription = BatchQueueError.aborted.localizedDescription
                } else {
                    switch result {
                    case .success:
                        job.progress = 1
                        job.status = .completed
                    case .failure(let error):
                        job.status = .failed
                        job.errorDescription = error.localizedDescription
                    }
                }
                self.completedJobs.append(job)
                job.completionBlock?(job)
                self.processNext()
            }
        }
    }
    
    @discardableResult
    private func performEIPPacking(for job: BatchJob) throws -> URL {
        guard let image = job.variant.image else { throw BatchQueueError.missingSource }
        let rawURL = URL(fileURLWithPath: image.path)
        let archiveURL = URL(fileURLWithPath: job.destinationPath)
        let configuredICC = job.exportSettings.iccProfilePath ?? ""
        let iccURL = FileManager.default.fileExists(atPath: configuredICC)
            ? URL(fileURLWithPath: configuredICC)
            : nil

        if let snapshot = job.eipVariant {
            try snapshot.write(original: rawURL, to: archiveURL, iccURL: iccURL)
        } else if rawURL.pathExtension.lowercased() == "eip" {
            try EIPManager.shared.copyPackage(at: rawURL, to: archiveURL)
        } else {
            let data = DataCoreManager.shared
            let requiresMask = job.variant.layers.contains { $0.maskUUID?.isEmpty == false }
            let maskURL: URL?
            if requiresMask, let databaseURL = data.documentURL {
                maskURL = try PersistedMaskLoader.location(
                    imageRow: image.mcImage?.settings ?? [:], originalURL: rawURL,
                    databaseURL: databaseURL, documentType: data.documentType.map(Int.init), requiresMask: true
                ).fileURL
            } else {
                maskURL = nil
            }
            try EIPManager.shared.packSource(
                at: rawURL, outputURL: archiveURL, maskURL: maskURL, iccURL: iccURL, requiresMask: requiresMask
            )
        }
        return archiveURL
    }

    private func resolveSubfolderTokens(_ format: String, variant: VariantBase, recipe: OutputRecipe) -> String {
        guard !format.isEmpty else { return "" }

        let tokens = CaptureNamingFormatter.parse(formatString: format)
        var result = ""
        for token in tokens {
            switch token.type {
            case .camera:
                result += variant.cameraName ?? "Camera"
            case .date:
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyyMMdd"
                result += formatter.string(from: Date())
            case .counter:
                result += String(format: "%04d", 1)
            case .sessionName:
                result += "CaptureSession"
            case .imageName:
                result += variant.renameName ?? variant.image?.displayName ?? "Untitled"
            case .jobName:
                result += "Job"
            case .recipeName:
                result += recipe.name
            case .subfolder:
                result += "Selects"
            case .delimiter:
                result += "/"
            case .customText:
                result += token.name
            }
        }

        return safeRelativePath(result)
            .replacingOccurrences(of: "//", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func sanitizedFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>").union(.controlCharacters)
        let components = name.components(separatedBy: invalid).filter { !$0.isEmpty }
        let candidate = components.joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? "Untitled" : candidate
    }

    private func safeRelativePath(_ path: String) -> String {
        path
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .map(sanitizedFileName)
            .joined(separator: "/")
    }

    private func availableDestination(for requestedURL: URL) -> URL {
        guard FileManager.default.fileExists(atPath: requestedURL.path) else { return requestedURL }
        let folder = requestedURL.deletingLastPathComponent()
        let base = requestedURL.deletingPathExtension().lastPathComponent
        let ext = requestedURL.pathExtension
        var counter = 1
        while true {
            let candidate = folder
                .appendingPathComponent("\(base)-\(counter)")
                .appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }
}

public enum BatchQueueError: LocalizedError {
    case missingSource
    case aborted

    public var errorDescription: String? {
        switch self {
        case .missingSource: return "The variant has no source image to export."
        case .aborted: return "The export was stopped."
        }
    }
}

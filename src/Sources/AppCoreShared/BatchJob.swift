import Foundation
import ImageCore

/// Represents a single export operation in the queue.
/// Based on _TtC12AppCoreShared8BatchJob metadata.
public class BatchJob: BaseObject, Identifiable {
    public let variant: VariantBase
    public let recipe: OutputRecipe
    public let destinationPath: String
    
    public enum Status: Int {
        case pending = 0
        case processing = 1
        case completed = 2
        case failed = 3
    }
    
    @Published public var status: Status = .pending
    @Published public var progress: Double = 0.0
    
    public init(variant: VariantBase, recipe: OutputRecipe, destinationPath: String, context: ObjectContext) {
        self.variant = variant
        self.recipe = recipe
        self.destinationPath = destinationPath
        super.init(managedObjectContext: context)
    }
}

/// Manages the queue of BatchJobs.
/// Based on _TtC12AppCoreShared10BatchQueue.
public class BatchQueue: ObservableObject {
    @Published public var pendingJobs: [BatchJob] = []
    @Published public var completedJobs: [BatchJob] = []
    @Published public var activeJob: BatchJob?
    
    private let namingService = ExportNaming()
    private let translator = ExportTranslator()
    private let pipeline = ImageCorePipeline()
    
    public init() {}
    
    public func addJob(variant: VariantBase, recipe: OutputRecipe, outputFolder: URL) {
        // Evaluate naming
        let fileName = namingService.evaluate(format: recipe.fileNameTokens, for: variant, recipe: recipe)
        let formatExt = recipe.format.rawValue.lowercased()
        let subfolder = resolveSubfolderTokens(recipe.outputSubfolder, variant: variant, recipe: recipe)
        let folderURL = subfolder.isEmpty ? outputFolder : outputFolder.appendingPathComponent(subfolder)
        let fullPath = folderURL.appendingPathComponent("\(fileName).\(formatExt)").path

        if !FileManager.default.fileExists(atPath: folderURL.path) {
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }
        
        let ctx = variant.managedObjectContext ?? ObjectContext()
        let job = BatchJob(variant: variant, recipe: recipe, destinationPath: fullPath, context: ctx)
        pendingJobs.append(job)
        
        // Auto-start if not busy
        if activeJob == nil {
            processNext()
        }
    }
    
    private func processNext() {
        guard !pendingJobs.isEmpty else {
            activeJob = nil
            return
        }
        
        let job = pendingJobs.removeFirst()
        activeJob = job
        job.status = .processing
        
        // Use Translator
        let (pSettings, eSettings) = translator.translate(variant: job.variant, recipe: job.recipe)
        
        // Use Pipeline
        DispatchQueue.global().async {
            // Setup RawImageRep for the variant
            let size = CGSize(width: 1000, height: 1000) // Placeholder for real sensor size
            let rep = RawImageRep(model: "Generic Sensor", size: size)
            
            self.pipeline.processToFile(input: rep, settings: pSettings, exportSettings: eSettings, destination: job.destinationPath)
            
            // Reconstructed EIP Packing (CORE-006)
            if job.recipe.packAsEIP {
                self.performEIPPacking(for: job)
            }
            
            DispatchQueue.main.async {
                job.status = .completed
                self.completedJobs.append(job)
                self.processNext()
            }
        }
    }
    
    private func performEIPPacking(for job: BatchJob) {
        guard let variant = job.variant as? VariantBase, let imagePath = variant.image?.path else { return }
        
        let rawURL = URL(fileURLWithPath: imagePath)
        let archiveURL = URL(fileURLWithPath: job.destinationPath).deletingPathExtension().appendingPathExtension("eip")
        
        // Gather sidecars (Simulation)
        // In real app, this would find .cos, masks, etc.
        
        do {
            try EIPManager.shared.packToEIP(rawURL: rawURL, settingsURL: nil, iccURL: nil, outputURL: archiveURL)
            print("[Batch] EIP Packed: \(archiveURL.lastPathComponent)")
            
            // Clean up the temporary exported file if it was just a sidecar for EIP
            // (Capture One usually packs the original RAW and sidecars)
        } catch {
            print("[Batch] EIP Packing failed: \(error)")
        }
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

        return result
            .replacingOccurrences(of: "//", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

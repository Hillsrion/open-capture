import AppCoreShared
import AppKit
import SwiftUI

/// Displays the actual completed BatchJobs and supports reveal/reprocess actions.
public struct ProcessHistoryToolView: View {
    @ObservedObject var batchQueue: BatchQueue

    public init(batchQueue: BatchQueue) {
        self.batchQueue = batchQueue
    }

    public var body: some View {
        COToolSection("Process History", toolID: "ProcessHistory") {
            VStack(spacing: 4) {
                HStack {
                    Button("Clear History") { batchQueue.clearCompleted() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        .disabled(batchQueue.completedJobs.isEmpty)
                    Spacer()
                }
                .padding(.bottom, 4)

                ScrollView {
                    VStack(spacing: 2) {
                        if batchQueue.completedJobs.isEmpty {
                            Text("No history available")
                                .font(.system(size: 11))
                                .foregroundColor(.gray)
                                .padding(.top, 12)
                        } else {
                            ForEach(batchQueue.completedJobs.reversed()) { job in
                                historyRow(job)
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
            }
            .padding(.vertical, 4)
        }
    }

    private func historyRow(_ job: BatchJob) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text((job.destinationPath as NSString).lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(job.recipe.name)
                    Text("•")
                    Text(statusLabel(job.status))
                    if let date = job.dateLastProcessed {
                        Text("•")
                        Text(date, style: .time)
                    }
                }
                .font(.system(size: 9))
                .foregroundColor(job.status == .failed ? .red.opacity(0.85) : CaptureOneTheme.Colors.textSecondary)
            }
            Spacer()
            Button(action: { batchQueue.retry(job) }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .help("Reprocess")
            Button(action: { reveal(job) }) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .disabled(!FileManager.default.fileExists(atPath: job.destinationPath))
            .help("Show in Finder")
        }
        .padding(6)
        .background(Color.white.opacity(0.05))
        .cornerRadius(4)
    }

    private func statusLabel(_ status: BatchJob.Status) -> String {
        switch status {
        case .pending: return "Pending"
        case .processing: return "Processing"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .aborted: return "Stopped"
        }
    }

    private func reveal(_ job: BatchJob) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: job.destinationPath)])
    }
}

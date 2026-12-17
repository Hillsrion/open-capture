import Foundation
import ImageCore

@main
struct LCCCheck {
    enum Failure: Error { case arguments, mismatch }
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { throw Failure.arguments }
        let raw = URL(fileURLWithPath: args[1])
        let reference = try NativeLCCProfile(data: Data(contentsOf: URL(fileURLWithPath: args[2]))).color
        let start = ProcessInfo.processInfo.systemUptime
        let actual = try LCCColorCast.analyze(at: raw)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let differences = zip(actual.gains, reference.gains).map { abs(Int($0) - Int($1)) }
        print("OpenC1", raw.lastPathComponent, "including decode", ms, "ms",
              "means", actual.means, "reference", reference.means, "entries", differences.count,
              "unequal", differences.filter { $0 != 0 }.count, "maximum", differences.max() ?? 0)
        guard actual == reference else { throw Failure.mismatch }
    }
}

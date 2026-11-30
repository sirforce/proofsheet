import Foundation
import MarkdownRenderKit

/// Test tool for crash safety (spec §18.7): saves two large versions of a file in a loop
/// through `SafeSave`, until it is killed. `CrashSafetyTests` kills it at random moments and
/// checks the file is always one complete version, never a mixture or a truncated file.
///   SaveTorture <file>
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: SaveTorture <file>\n".utf8))
    exit(2)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let versionA = Data(repeating: 0x41, count: 3_000_000) + Data("\nA-END\n".utf8)
let versionB = Data(repeating: 0x42, count: 2_000_000) + Data("\nB-END\n".utf8)
print("ready")
fflush(stdout)
var iteration = 0
while true {
    _ = try? SafeSave.write(iteration.isMultiple(of: 2) ? versionA : versionB, to: url)
    iteration += 1
}

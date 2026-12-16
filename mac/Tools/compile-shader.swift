// Compile the exact runtime source on devices with no offline Metal SDK.
import Foundation
import Metal
guard let gpu=MTLCreateSystemDefaultDevice() else {fatalError("No Metal device")}
let source=try CommandLine.arguments.dropFirst().map{try String(contentsOfFile:$0,encoding:.utf8)}.joined(separator:"\n")
let library=try gpu.makeLibrary(source:source,options:nil)
print(gpu.name, "MSL", library.functionNames)

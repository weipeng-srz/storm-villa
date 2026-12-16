import Foundation
import Darwin

// Swap complete bundles on APFS after signature and resource validation.
// The build script owns the assembly directory and releases the old bundle.
let from=CommandLine.arguments[1],to=CommandLine.arguments[2]
let flags=FileManager.default.fileExists(atPath:to) ? UInt32(RENAME_SWAP):UInt32(RENAME_EXCL)
if renamex_np(from,to,flags) != 0 {
    perror("Installing CapeRain")
    exit(1)
}

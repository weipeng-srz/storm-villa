import Foundation
import Darwin

// Atomically install a verified bundle with renamex_np(RENAME_SWAP/EXCL) on
// APFS. The build script owns the new bundle, runs pre-install checks and
// rolls back by calling this tool again if the installed copy fails
// verification. Both bundles must carry the Cape Rain identifier; a symbolic
// link, a non-bundle file or a target outside a Build/ directory is refused.
// Only the two bundle paths are renamed, so user data (photos in ~/Pictures,
// preferences) and any other installed app are never moved.
let expectedID = "studio.caperain.sanctuary"
let arguments = CommandLine.arguments
func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}
guard arguments.count == 3 else {
    fail("Usage: install.swift <new.app> <installed.app>")
}
let from = URL(fileURLWithPath: arguments[1]).standardizedFileURL
let to = URL(fileURLWithPath: arguments[2]).standardizedFileURL

func kind(_ url: URL) -> (exists: Bool, symlink: Bool, directory: Bool, file: Bool) {
    var info = stat()
    if lstat(url.path, &info) != 0 { return (false, false, false, false) }
    let type = info.st_mode & S_IFMT
    return (true, type == S_IFLNK, type == S_IFDIR, type == S_IFREG)
}
func bundleID(_ app: URL) -> String? {
    guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
          let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
          let dictionary = plist as? [String: Any],
          let identifier = dictionary["CFBundleIdentifier"] as? String else { return nil }
    return identifier
}

guard from.path.hasPrefix("/"), to.path.hasPrefix("/") else {
    fail("Install paths must be absolute")
}
guard to.pathExtension == "app" else {
    fail("Install target must be an .app bundle: " + to.path)
}
let targetParent = to.deletingLastPathComponent()
guard targetParent.lastPathComponent == "Build" else {
    fail("Install target must live in a Build directory: " + to.path)
}

let source = kind(from), target = kind(to), parent = kind(targetParent)
guard source.exists, !source.symlink, source.directory else {
    fail("New bundle is missing, not a directory or a symbolic link: " + from.path)
}
guard parent.exists, !parent.symlink, parent.directory else {
    fail("Install directory is missing, not a directory or a symbolic link: " + targetParent.path)
}
guard bundleID(from) == expectedID else {
    fail("New bundle has an unexpected identifier: " + from.path)
}

if target.exists {
    // Never replace a symlink or a non-bundle; an unrelated app in the way is
    // left untouched for the user to move or remove.
    guard !target.symlink, target.directory else {
        fail("Refusing to replace a non-bundle or symbolic link: " + to.path)
    }
    guard bundleID(to) == expectedID else {
        fail("Refusing to replace an unrelated app: " + to.path)
    }
    if renamex_np(from.path, to.path, UInt32(RENAME_SWAP)) != 0 {
        perror("Installing CapeRain")
        exit(1)
    }
} else {
    if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) != 0 {
        perror("Installing CapeRain")
        exit(1)
    }
}

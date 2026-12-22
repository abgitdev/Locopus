import Foundation
import CryptoKit

// The caller has already verified the bundle, product paths and idle state.
let fm = FileManager.default
let args = CommandLine.arguments
let checkOnly = args.dropFirst().first == "--check"
let inputs = args.dropFirst(checkOnly ? 2 : 1)
guard inputs.count >= 3 else { exit(64) }
let locations = inputs.suffix(3).map { URL(fileURLWithPath: $0).standardizedFileURL }
let app = locations.last!
guard app.pathExtension == "app", Bundle(url: app)?.bundleIdentifier == "local.locopus.desktop",
      URL(fileURLWithPath: args[0]).resolvingSymlinksInPath().path == app.appendingPathComponent("Contents/MacOS/Cleanup").path
else { exit(64) }
let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL
let base = home.appendingPathComponent("Library")
guard ["/Applications/Locopus.app", home.appendingPathComponent("Applications/Locopus.app").path].contains(app.path),
      locations[locations.count - 3].path == base.appendingPathComponent("Logs/Locopus").path,
      locations[locations.count - 2].path == base.appendingPathComponent("Application Support/Locopus").path
else { exit(64) }
let model = ProcessInfo.processInfo.environment["LOCOPUS_MODEL"] ?? ""
let modelPath = model.isEmpty ? "" : URL(fileURLWithPath: model).resolvingSymlinksInPath().path
// The fingerprint covers both the size and the bytes read from the same file descriptor.
func matchesFile(_ url: URL, _ fingerprint: Substring) throws -> Bool {
    let parts = fingerprint.split(separator: ":", maxSplits: 1)
    guard parts.count == 2, let size = Int64(parts[0]), parts[1].count == 64 else { return false }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return false }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == size else { return false }
    var remaining = size
    var hash = SHA256()
    while remaining > 0 {
        guard let chunk = try file.read(upToCount: Int(min(remaining, 1024 * 1024))), !chunk.isEmpty else { return false }
        hash.update(data: chunk)
        remaining -= Int64(chunk.count)
    }
    let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
    var current = stat()
    return digest == parts[1] && lstat(url.path, &current) == 0 &&
        current.st_dev == info.st_dev && current.st_ino == info.st_ino &&
        current.st_size == info.st_size && current.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec &&
        current.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
}

func matchesAuxiliary(_ url: URL, _ fingerprint: Substring) throws -> Bool {
    guard url.resolvingSymlinksInPath().path == url.path else { return false }
    var names = ["config.json", "model.safetensors"]
    switch url.lastPathComponent {
    case "Qwen4-35B-A3B-DFlash2", "Inkling-2-Mini-DFlash2": break
    case "DFlash2":
        guard url.path == home.appendingPathComponent("Models/DFlash2").path else { return false }
    case "Muse-Glimmer-1.5-30B-INT4-assistant":
        names += ["model.safetensors.index.json", "packed_quant_config.json"]
    case "mmproj-Qwen4-35B-A3B-F16.gguf":
        return try matchesFile(url, fingerprint)
    default:
        return false
    }
    let hashes = fingerprint.split(separator: ",")
    guard hashes.count == names.count,
        Set(try fm.contentsOfDirectory(atPath: url.path)) == Set(names) else { return false }
    return try zip(names, hashes).allSatisfy { name, hash in
        try matchesFile(url.appendingPathComponent(name), hash)
    }
}

var targets: [URL] = []
var fingerprints: [URL: Substring] = [:]
for record in inputs.dropLast(3) {
    let parts = record.split(separator: "|", maxSplits: 1)
    guard parts.count == 2, parts[1].hasPrefix("/") else { exit(65) }
    let url = URL(fileURLWithPath: String(parts[1])).standardizedFileURL
    guard modelPath != url.path, !modelPath.hasPrefix(url.path + "/") else { continue }
    if fingerprints[url] == nil {
        targets.append(url)
        fingerprints[url] = parts[0]
    }
}
for url in locations where fm.fileExists(atPath: url.path) {
    guard url.resolvingSymlinksInPath().path == url.path,
          modelPath != url.path, !modelPath.hasPrefix(url.path + "/") else { exit(65) }
    targets.append(url)
}
// No wildcard matching. The installer and desktop have separate macOS caches.
#if CLEANUP_TEST
let systemCache = home.appendingPathComponent("SystemCache")
#else
var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
let length = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
guard length > 1, length <= buffer.count else { exit(65) }
let systemCache = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
#endif
for id in ["local.locopus.desktop", "local.locopus.installer"] {
    let relatives = ["Preferences/\(id).plist", "Saved Application State/\(id).savedState",
                     "Caches/\(id)", "HTTPStorages/\(id)", "HTTPStorages/\(id).binarycookies", "WebKit/\(id)"]
    let paths = relatives.map { base.appendingPathComponent($0) } + [systemCache.appendingPathComponent(id)]
    for url in paths where fm.fileExists(atPath: url.path) {
        guard url.resolvingSymlinksInPath().path == url.path,
              modelPath != url.path, !modelPath.hasPrefix(url.path + "/") else { exit(65) }
        targets.append(url)
    }
}
if checkOnly {
    // Auxiliary files which no longer match their fingerprints will be left in place.
    let required = targets.filter { fingerprints[$0] == nil }
    guard required.allSatisfy({ fm.isWritableFile(atPath: $0.deletingLastPathComponent().path) }) else { exit(65) }
    exit(0)
}
var moved: [(URL, URL)] = []
var movedTargets: [URL] = []
do {
    for url in targets {
        if let fingerprint = fingerprints[url],
           (try? matchesAuxiliary(url, fingerprint)) != true { continue }
        #if CLEANUP_TEST
        // A filesystem fixture exercises the same move and rollback paths without touching Trash.
        let trash = home.appendingPathComponent("MockTrash")
        let testURL = trash.appendingPathComponent(String(moved.count))
        try fm.moveItem(at: url, to: testURL)
        moved.append((testURL, url))
        #else
        var destination: NSURL?
        try fm.trashItem(at: url, resultingItemURL: &destination)
        if let destination { moved.append((destination as URL, url)) }
        #endif
        movedTargets.append(url)
    }
    guard !movedTargets.contains(where: { fm.fileExists(atPath: $0.path) }) else { throw CocoaError(.fileWriteUnknown) }
} catch {
    var rollbackFailed = false
    for (from, to) in moved.reversed() {
        do {
            try fm.moveItem(at: from, to: to)
        } catch {
            rollbackFailed = true
            FileHandle.standardError.write(Data("Could not restore \(to.lastPathComponent) from Trash.\n".utf8))
        }
    }
    exit(rollbackFailed ? 2 : 1)
}

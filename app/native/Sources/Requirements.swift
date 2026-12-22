import Foundation

struct MacInfo: Decodable {
    let chip: String
    let version: String
    let gigabytes: Int
    let checks: [Bool]
    let splashSupported: Bool
    // The architecture check establishes Apple silicon. The chip name is informational.
    var supported: Bool { checks.count == 4 && checks[0] && checks[2] && checks[3] }

    static func read(root: URL, environment: [String: String]?) -> MacInfo? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [root.appendingPathComponent("lib/install.sh").path, "--check-mac-json"]
        task.environment = environment
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        task.standardOutput = pipe
        do { try task.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0, let value = try? JSONDecoder().decode(Self.self, from: data),
              value.checks.count == 4 else { return nil }
        return value
    }
}

enum LightningDepth {
    static let modes = ["auto"] + (1...8).map(String.init) + ["off"]

    static func label(_ mode: String) -> String {
        switch mode {
        case "off": return tr("omlx.off")
        case "auto": return tr("omlx.auto")
        case "dflash2": return "DFlash2"
        default: return mode
        }
    }
}

enum Engine: String, CaseIterable {
    case splash, omlx, llama, mtp

    var title: String { tr("engine." + rawValue) }
    var packageName: String { self == .splash ? "Splash" : self == .omlx ? "oMLX" : "llama.cpp" }
    var phase: String { self == .mtp ? "llama" : rawValue }

    func explanation(gguf: Bool) -> String {
        tr(self == .splash ? (gguf ? "engine.splash.gguf" : "engine.splash.mlx") : "engine." + rawValue + ".info")
    }

    func supports(gguf: Bool, mtp: Bool, splashSupported: Bool = true) -> Bool {
        switch self {
        case .splash: return splashSupported
        case .omlx: return !gguf
        case .llama: return gguf
        case .mtp: return gguf && mtp
        }
    }
}

func modelDisplayName(_ path: String) -> String {
    guard !path.isEmpty else { return "—" }
    // In the Hugging Face cache the folder is a commit number: models--owner--name/snapshots/<commit>.
    let folder = path.replacingOccurrences(of: #"/snapshots/[0-9a-f]+/?$"#, with: "", options: .regularExpression)
    let name = URL(fileURLWithPath: folder).lastPathComponent
        .replacingOccurrences(of: "^models--.+--", with: "", options: .regularExpression)
    return name.replacingOccurrences(of: #"(?i)(-[0-9]{5}-of-[0-9]{5})?\.gguf$"#,
                                     with: "", options: .regularExpression)
}

struct ModelChoice: Decodable, Equatable, Identifiable {
    let path: String
    let format: String
    let bytes: Int64
    let mtp: Bool
    let engine: String
    var id: String { path }
    var mtpKind: String?
    var omlxMTP: String?
    var omlxTrusted: Bool?
    var omlxDFlash: Bool?
    // False when Locopus knows no DFlash2 for the model.
    var splashModel: Bool?
    var configured: Bool?
    var network: Bool?
    var name: String { modelDisplayName(path) }
    var size: String {
        (Double(bytes) / 1e9).formatted(.number.locale(Language.locale).precision(.fractionLength(1)))
    }
}

import AppKit
import Foundation

func mustFail(_ body: () throws -> Void) {
    do { try body(); fatalError("Expected failure") } catch {}
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).deletingLastPathComponent().deletingLastPathComponent()
func mac(_ cpu: String, _ version: String, _ gb: Int) -> MacInfo {
    var env = ProcessInfo.processInfo.environment
    env["QWEN4_TEST_ARCH"] = cpu == "Intel" ? "x86_64" : "arm64"
    env["QWEN4_TEST_CHIP"] = cpu
    env["QWEN4_TEST_MACOS"] = version
    env["QWEN4_TEST_MEM_GB"] = String(gb)
    return MacInfo.read(root: root, environment: env)!
}
for chip in ["Apple M3", "Apple M4", "Apple M10 Pro"] {
    let info = mac(chip, "26.4", 32)
    precondition(info.supported && info.splashSupported)
}
for chip in ["Apple M1 Pro", "Apple M1 Max", "Apple M2 Ultra"] {
    let info = mac(chip, "26.4", 32)
    precondition(info.supported && info.checks[1] && !info.splashSupported)
}
let unknownChip = mac("unknown", "27.0", 64)
precondition(unknownChip.supported && !unknownChip.checks[1] && !unknownChip.splashSupported)
let intel = mac("Intel", "27.0", 64)
precondition(!intel.supported && !intel.splashSupported)
precondition(!mac("Apple M4", "26.3", 64).supported)
precondition(!mac("Apple M4", "26.4", 31).supported)
let current = MacInfo.read(root: root, environment: nil)!
print(current.chip, current.version, current.gigabytes, current.checks)

let lines = try String(contentsOfFile: ".build/events.jsonl", encoding: .utf8)
    .split(separator: "\n").map { Data($0.utf8) }
precondition(lines.count == 5)
var progress = ProgressStream(.install)
mustFail { try progress.receive(Data("not json".utf8)) }
let first = try progress.receive(lines[0])
precondition(first.params["path"] == "Путь \"Q\"\\test\n\tстрока")
try progress.receive(lines[1])
try progress.receive(lines[2])
mustFail { try progress.receive(lines[0]) }
mustFail { try progress.verifyExit(0) }
try progress.receive(lines[3])
mustFail { try progress.verifyExit(1) }
try progress.verifyExit(0)
mustFail { try progress.receive(lines[3]) }
var uninstall = ProgressStream(.uninstall)
mustFail { try uninstall.receive(lines[0]) }
try uninstall.receive(lines[4])
precondition(uninstall.last?.errorCode == "BACKUP_WRITE")
mustFail { try uninstall.verifyExit(0) }
let bundle = Bundle(path: CommandLine.arguments[1])!
precondition(bundle.localizedString(forKey: "app.name", value: nil, table: nil) == "Locopus")
let iconFile = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as! String
let icon = NSImage(contentsOf: bundle.url(forResource: iconFile, withExtension: nil)!)!
precondition(icon.isValid)
for size in [16, 32, 128, 256, 512, 1024] {
    precondition(icon.representations.contains { $0.pixelsWide == size && $0.pixelsHigh == size })
}
print("OK: requirements, Bash → Swift, localization, icon")

precondition(modelDisplayName("/m/Gemma-4-Q4-00001-of-00003.gguf") == "Gemma-4-Q4" && modelDisplayName("/m/Gemma 4") == "Gemma 4")
precondition(modelDisplayName("/hub/models--mlx-community--gemma-4-27b-it-4bit/snapshots/0a1b2c3d4e5f") == "gemma-4-27b-it-4bit")
precondition(Language.resolve("en", preferred: ["ru"]) == "en")
precondition(Language.resolve("system", preferred: ["de-DE", "ru-RU", "en-US"]) == "ru")
precondition(Language.resolve("system", preferred: ["en-GB"]) == "en")
precondition(Language.resolve("system", preferred: ["de-DE", "fr-FR"]) == "en" && Language.resolve("system", preferred: []) == "en")
precondition(bundle.developmentLocalization == "en")
func entries(_ language: String) throws -> [String:String] {
    let path = bundle.resourceURL!.appendingPathComponent(language + ".lproj")
    let bytes = try Data(contentsOf: path.appendingPathComponent("Localizable.strings"))
    let values = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! [String:String]
    precondition(String(decoding: bytes, as: UTF8.self).split(separator: "\n").count == values.count)
    let guide = try String(contentsOf: path.appendingPathComponent("Guide.md"), encoding: .utf8)
    precondition(["`medium`", "`high`", "`max`", "`xhigh`"].allSatisfy { guide.contains($0) })
    return values
}
let ru = try entries("ru"), en = try entries("en")
precondition(en["about.project"] == "Project on GitHub")
precondition(en["about.licenses"] == "Licenses and notices")
precondition(en["support"] == "Support on Ko-fi")
precondition(ru["about.project"] == "Проект на GitHub" && ru["about.licenses"] == "Лицензии и уведомления")

precondition(Set(ru.keys) == Set(en.keys))
for (key, value) in ru {
    let other = en[key]!
    precondition(!other.isEmpty && !value.isEmpty)
    precondition(value.matches(of: try! Regex("%[@d]")).map { String($0.0) } ==
                 other.matches(of: try! Regex("%[@d]")).map { String($0.0) }, key)
}
print("OK: language choice and formatting for \(en.count) keys")

for language in ["ru", "en"] {
    let resources = Bundle(url: bundle.resourceURL!.appendingPathComponent(language + ".lproj"))!
    let locale = Locale(identifier: language)
    for (count, russian, english) in [(1, "токен", "token"), (2, "токена", "tokens"),
                                      (5, "токенов", "tokens"), (11, "токенов", "tokens"),
                                      (21, "токен", "tokens"), (1024, "токена", "tokens")] {
        let unit = language == "ru" ? russian : english
        let number = count.formatted(.number.locale(locale))
        for key in ["context.active", "context.client"] {
            let format = resources.localizedString(forKey: key, value: nil, table: nil)
            let localized = String(format: format, locale: locale, arguments: [count, number])
            precondition(localized.range(of: "\(number) \(unit)(?:[ .]|$)", options: .regularExpression) != nil, localized)
        }
    }
}
print("OK: Russian and English token count forms")

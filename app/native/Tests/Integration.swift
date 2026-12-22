import Foundation
import SwiftUI

@main
struct Integration {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let app = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("Locopus.app")
        let bundle = Bundle(url: app)!
        precondition(AboutLocopus.projectURL(in: bundle)?.absoluteString == "https://github.com/abgitdev/Locopus")
        precondition(AboutLocopus.supportURL.absoluteString == "https://ko-fi.com/abgitdev")
        let licenses = try AboutLocopus.licenses(in: bundle)
        precondition(licenses[0].contains("MIT License") && licenses[1].contains("## Obtained separately"))
        print("OK: About links and bundled licenses")
        let data = try Data(contentsOf: root.appendingPathComponent("status.json"))
        let status = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        precondition(status?["engine"] as? String == "mtp" && status?["windows"] as? Int == 0)
        precondition(Engine.omlx.supports(gguf: false, mtp: false))
        precondition(!Engine.omlx.supports(gguf: true, mtp: true))
        var lightning = try JSONDecoder().decode(Snapshot.self, from: data)
        lightning.engine = "splash"
        lightning.splashTokenizerMissing = true
        precondition(lightning.needsSetup(.splash) && lightning.projectProblem == "tokenizer")
        lightning.engine = "omlx"
        lightning.running_engine = "omlx"
        lightning.state = "ready"
        lightning.mtpKind = "mlx"
        lightning.omlxNeedsCode = true
        precondition(lightning.projectProblem == "omlx-code")
        lightning.omlxTrusted = true
        lightning.runningSpeculation = "lightning-auto,trusted,jobs1,ramauto"
        lightning.limit = "auto"
        lightning.omlxConcurrent = 1
        precondition(!lightning.needsRestart && lightning.runningJobs == 1)
        lightning.omlxConcurrent = 2
        precondition(lightning.needsRestart)
        lightning.omlxConcurrent = 1
        lightning.limit = "18"
        precondition(lightning.needsRestart)
        lightning.limit = "auto"
        lightning.mtpAccepted = 10
        lightning.mtpGenerated = 12
        lightning.omlxPhase = "paused"
        precondition(lightning.mtpRuntime.text == tr("omlx.paused"))
        lightning.omlxPhase = "probe"
        precondition(lightning.mtpRuntime.text == tr("omlx.probe"))
        lightning.omlxPhase = "finished"
        precondition(lightning.mtpRuntime.text == tr("omlx.last","10","12"))
        precondition(LightningDepth.modes == ["auto","1","2","3","4","5","6","7","8","off"])
        for mode in LightningDepth.modes {
            lightning.omlxMTP = mode
            precondition(lightning.needsRestart == (mode != "auto"))
            precondition(lightning.runningLightningLabel == "MTP " + LightningDepth.label("auto"))
            lightning.runningSpeculation = "lightning-" + mode + ",trusted,jobs1,ramauto"
            precondition(!lightning.needsRestart && lightning.runningLightningLabel == "MTP " + LightningDepth.label(mode))
            precondition(lightning.lightningLabel.hasSuffix(LightningDepth.label(mode)))
            lightning.runningSpeculation = "lightning-auto,trusted,jobs1,ramauto"
        }
        lightning.mtpKind = "unknown"
        lightning.omlxMTP = "8"
        precondition(lightning.lightningMode == "off")
        lightning.omlxDFlash = false
        precondition(lightning.needsSetup(.omlx) && lightning.lightningMode == "off")
        lightning.omlxDFlash = true
        lightning.omlxAvailable = true
        lightning.runningSpeculation = "dflash2,trusted,jobs1,ramauto"
        precondition(!lightning.needsSetup(.omlx) && !lightning.needsRestart && lightning.lightningLabel == "DFlash2" && lightning.runningLightningLabel == "DFlash2")
        precondition(lightning.mtpRuntime.text == tr("runtime.count.active", "10", "12"))
        lightning.mtpGenerated = nil
        precondition(lightning.mtpRuntime.text == tr("dflash.runtime.wait"))
        lightning.omlxAvailable = false
        precondition(lightning.needsSetup(.omlx))
        print("OK: DFlash2 for Muse in oMLX")
        let env = ProcessInfo.processInfo.environment
        let session = SetupSession(root: root, environment: env)
        @MainActor func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<400 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            throw CocoaError(.fileReadUnknown)
        }
        precondition(session.checkingMac && session.mac == nil && !session.canInstall)
        await session.checkMac()
        precondition(!session.checkingMac && session.mac?.supported == true && session.mac?.splashSupported == true)
        let missing = SetupSession(root: root.appendingPathComponent("missing-tools"), environment: env)
        await missing.checkMac()
        precondition(!missing.checkingMac && missing.mac == nil && !missing.canInstall)
        let splash = SetupSession(root: root, environment: env)
        await splash.checkMac()
        splash.configureEngine(.splash, modelPath: root.appendingPathComponent("models/Тест Qwen4-35B MLX").path)
        try await wait { !splash.active }
        precondition(splash.reconfiguring && splash.page == .model && splash.engine == .splash && splash.canInstall)
        var m1Environment = env
        m1Environment["QWEN4_TEST_CHIP"] = "Apple M1 Pro"
        m1Environment["QWEN4_HOME"] = root.appendingPathComponent("m1-config").path
        let m1 = SetupSession(root: root, environment: m1Environment)
        await m1.checkMac()
        precondition(m1.mac?.supported == true && m1.mac?.splashSupported == false)
        m1.search()
        try await wait { !m1.active }
        precondition(m1.models.count == 2 && m1.canInstall)
        let m1GGUF = m1.models.first { $0.format == "gguf" }!
        m1.select(m1GGUF)
        precondition(m1.engine == .llama && m1.availableEngines(for: m1GGUF) == [.llama, .mtp])
        m1.search(root.appendingPathComponent("models/Тест Qwen4-35B MLX"))
        try await wait { !m1.active }
        precondition(m1.choice?.format == "mlx" && m1.engine == .omlx && m1.availableEngines(for: m1.choice!) == [.omlx] && m1.canInstall)
        session.select(ModelChoice(path: "/Models/A.gguf", format: "gguf", bytes: 42, mtp: true, engine: "splash"))
        precondition(session.engine == .splash)
        // The engine list says which model format a greyed engine needs.
        var formats = Desktop().snapshot
        formats.model = "ok"; formats.mlx = true
        precondition(Engine.allCases.map { formats.neededFormat($0) } == [nil, nil, "gguf", "gguf"])
        formats.mlx = false
        precondition(Engine.allCases.map { formats.neededFormat($0) } == [nil, "mlx", nil, nil])
        formats.model = "unavailable"
        precondition(Engine.allCases.allSatisfy { formats.neededFormat($0) == nil })
        // A model without a known DFlash2: Splash is neither chosen nor offered, even if it was saved.
        for (format, engine) in [("gguf", Engine.llama), ("mlx", .omlx)] {
            var unknown = ModelChoice(path: "/Models/Gemma", format: format, bytes: 42, mtp: false, engine: "splash")
            unknown.splashModel = false
            session.select(unknown)
            precondition(session.engine == engine && session.availableEngines(for: unknown) == [engine])
        }
        session.select(ModelChoice(path: "/Models/A.gguf", format: "gguf", bytes: 42, mtp: true, engine: "mtp"))
        precondition(session.engine == .mtp)
        session.search()
        try await wait { !session.active }
        precondition(session.models.count == 2 && session.issue == nil)
        precondition(session.choice?.configured == true && session.engine == .mtp)
        session.search(root.appendingPathComponent("models/Тест Qwen4-35B MLX"))
        try await wait { !session.active }
        precondition(session.choice?.format == "mlx" && session.choice?.mtpKind == "mlx" && session.engine == .splash)
        let failure = root.appendingPathComponent("home/fail")
        let delay = root.appendingPathComponent("home/delay")
        try Data().write(to: failure)
        session.install()
        try await wait { !session.active }
        precondition(session.issue == "ICONS" && session.page == .install)
        try FileManager.default.removeItem(at: failure)
        try Data().write(to: delay)
        session.install()
        try await wait { session.progress.last?.step == 10 }
        session.stop()
        try await wait { !session.active }
        precondition(session.issue == "CANCELLED")
        try FileManager.default.removeItem(at: delay)
        session.install()
        try await wait { !session.active }
        precondition(session.page == .done && session.issue == nil)
        precondition(session.progress.last?.params["engine"] == "splash")
        let cli = LocalCLI(executable: root.appendingPathComponent("bin/locopus"), environment: env)
        for command in [["permissions","plan"], ["memory","12"], ["context","96K"], ["port","auto"], ["omlx-mtp","7"], ["omlx-concurrent","3"]] {
            _ = try await cli.run(command)
        }
        let original = try await cli.snapshot()
        precondition(original.permission == "plan" && original.limit == "12" && original.context == "96K")
        let backup = PreferencesCopy(original, recent: [root.path])
        let directory = root.appendingPathComponent("Backup")
        try backup.save(in: directory)
        let savedFile = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)[0]
        let backupData = try Data(contentsOf: savedFile)
        let fields = try JSONSerialization.jsonObject(with: backupData) as! [String: Any]
        precondition(Set(fields.keys) == ["version","created","port","memory","engine","permission","context","recent","omlxMTP","omlxConcurrent"])
        precondition(PreferencesCopy.discover(in: directory)?.path == savedFile.path)
        var changed = fields
        changed["version"] = 99
        let badFile = directory.appendingPathComponent("Locopus-9999999999.json")
        try JSONSerialization.data(withJSONObject: changed).write(to: badFile)
        precondition(PreferencesCopy.discover(in: directory)?.path == savedFile.path)
        do { _ = try PreferencesCopy.read(badFile); fatalError("unsupported format") } catch {}
        changed["version"] = 1
        changed["omlxMTP"] = "9"
        let invalidDepth = try JSONDecoder().decode(PreferencesCopy.self, from: JSONSerialization.data(withJSONObject: changed))
        do { try invalidDepth.validate(); fatalError("invalid MTP depth") } catch {}
        changed.removeValue(forKey: "omlxMTP")
        changed["omlxConcurrent"] = 0
        let badJobs = try JSONDecoder().decode(PreferencesCopy.self, from: JSONSerialization.data(withJSONObject: changed))
        do { try badJobs.validate(); fatalError("invalid job count") } catch {}
        changed.removeValue(forKey: "omlxConcurrent")
        _ = try await cli.run(["omlx-concurrent","1"])
        _ = try await cli.run(["omlx-mtp","4"])
        changed["permission"] = "bypassPermissions"
        changed["context"] = "1M"
        let elevated = try JSONDecoder().decode(PreferencesCopy.self, from: JSONSerialization.data(withJSONObject: changed))
        try await elevated.restore(using: cli)
        let safe = try await cli.snapshot()
        precondition(safe.permission == "default" && safe.context == "1M" && safe.omlxMTP == "4" && safe.omlxConcurrent == 1)
        do { try backup.save(in: root.appendingPathComponent("Locopus.app/Contents")); fatalError("unsafe backup location") } catch {}
        _ = try await cli.run(["permissions","acceptEdits"])
        try await JSONDecoder().decode(PreferencesCopy.self, from: backupData).restore(using: cli)
        let restored = try await cli.snapshot()
        let paths = try await cli.text(["recent"])
        precondition(restored.permission == "plan" && paths == root.path && restored.omlxMTP == "7" && restored.omlxConcurrent == 3)
        let desktop = Desktop(cli: cli)
        await desktop.refresh(projectList: true)
        precondition(desktop.snapshot.mlx && desktop.refreshedAt != nil && !desktop.stale)
        let terminal = root.appendingPathComponent("home/terminal")
        desktop.selected = root.appendingPathComponent("models/Тест Qwen4-35B MLX").path
        desktop.openProject()
        precondition(!desktop.working && desktop.session != nil && !FileManager.default.fileExists(atPath: terminal.path))
        let opened = desktop.session
        desktop.session = nil
        desktop.snapshot.engine = "omlx"
        desktop.snapshot.omlxNeedsCode = true
        desktop.openProject()
        precondition(desktop.confirmation == .python && desktop.session == nil && desktop.feedback == nil)
        desktop.confirmation = nil
        desktop.confirm(.python)
        try await wait { !desktop.working }
        let trust = try String(contentsOf: root.appendingPathComponent("runtime/config.env"), encoding: .utf8)
        precondition(trust.range(of: "QWEN4_OMLX_TRUST=\"[0-9a-f]{64}\"", options: .regularExpression) != nil && desktop.feedback == nil)
        precondition(desktop.session != nil)
        desktop.session = nil
        desktop.perform(["omlx-trust","off",desktop.snapshot.model_path])
        try await wait { !desktop.working }
        precondition(desktop.snapshot.engine == "splash" && desktop.session == nil)
        desktop.session = opened
        var draft = desktop.session!
        draft.context = "2M"
        desktop.submit(draft)
        precondition(!desktop.working && desktop.session != nil)
        precondition(ContextSize.tokens("1024K") == 1_048_576 && ContextSize.tokens("1M") == 1_000_000)
        draft.context = "1M"
        draft.mode = "acceptEdits"
        desktop.submit(draft)
        try await wait { !desktop.working }
        precondition(desktop.feedback == nil && desktop.panel == .status && desktop.snapshot.context == "1M")
        precondition(desktop.snapshot.permission == "plan")
        let firstSession = try String(contentsOf: terminal, encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        let command = try String(contentsOfFile: firstSession, encoding: .utf8)
        precondition(command.contains("--locopus acceptEdits 1M splash"))
        desktop.perform(["restart"])
        precondition(desktop.session?.restart == true && !desktop.working)
        desktop.submit(desktop.session!)
        try await wait { !desktop.working }
        let sessions = try String(contentsOf: terminal, encoding: .utf8).split(separator: "\n")
        precondition(sessions.count == 2 && sessions[0] != sessions[1] && desktop.feedback == nil)
        precondition(String(sessions[0]) == firstSession)
        precondition(!FileManager.default.fileExists(atPath: firstSession))
        precondition(FileManager.default.fileExists(atPath: String(sessions[1])))
        let failureMarker = root.appendingPathComponent("home/fail-open")
        try Data().write(to: failureMarker)
        desktop.openProject()
        desktop.submit(desktop.session!)
        try await wait { !desktop.working }
        precondition(desktop.feedback != nil)
        try FileManager.default.removeItem(at: failureMarker)
        print("OK: open and restart request separate Terminal sessions, handle LaunchServices failure")
        let sampleLog = root.appendingPathComponent("log/server.log")
        try """
        11:20:30 TTFT of request 8: 120.5 ms: own prefill 100, claim wait 0
        11:20:31 TTFT of request 9: 50 ms: own prefill 20, claim wait 0
        11:20:32 Done · request 8 · input 1,000 · cached 960 · output 120 · TTFT 0.1s · 45.2 tok/s · 3.0 tok/cycle
        """.write(to: sampleLog, atomically: true, encoding: .utf8)
        async let refreshA: Void = desktop.refresh()
        async let refreshB: Void = desktop.refresh()
        _ = await (refreshA, refreshB)
        try await wait { !desktop.updating && desktop.snapshot.samples?.count == 1 }
        precondition(desktop.snapshot.samples?.first?.cycleTokens == 3.0)
        let measured = desktop.snapshot.samples!.first!
        precondition(measured.prefill == 400 && measured.decode == 45.2 && measured.ttft == 120.5)
        precondition(measured.input == 1000 && measured.cached == 960 && measured.output == 120)
        let history = (1...5).map { request in
            var sample = measured
            sample.output = request
            return sample
        }
        for limit in 1...5 {
            let before = PerformanceTile(samples: [measured], latest: measured, copy: { _ in }, rowLimit: .constant(limit))
            precondition(before.visibleSamples.count == 1)
            let after = PerformanceTile(samples: history, latest: history[0], copy: { _ in }, rowLimit: .constant(limit))
            precondition(after.visibleSamples.map(\.output) == Array(1...limit).map(Optional.some))
        }
        print("OK: selected request-history row limit survives new samples")
        try """
        2000-01-01 10:00:10,000 - omlx.server - INFO - Anthropic message: model=test, 100 tokens in 6.00s (20.0 tok/s)
        2000-01-01 10:00:20,000 - omlx.server - INFO - Anthropic message: model=test, 200 tokens in 20.00s (25.0 tok/s)
        2000-01-01 10:00:25,000 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - MTP[2] finish=stop tokens=240 cycles=100 tok/cycle=2.40 accept=140/200
        2000-01-01 10:00:25,100 - omlx.server - INFO - Anthropic message: model=test, 240 tokens in 10.00s (30.0 tok/s)
        """.write(to: sampleLog, atomically: true, encoding: .utf8)
        let omlxStatus = try await cli.snapshot()
        precondition(omlxStatus.omlxPhase == "finished" && omlxStatus.omlxActive == false)
        let rows = omlxStatus.samples!
        precondition(rows.map(\.clock) == ["10:00:25", "10:00:20", "10:00:10"])
        precondition(rows.map(\.output) == [240,200,100])
        precondition(rows.map(\.decode) == [30,25,20])
        precondition(rows.map(\.elapsedSeconds) == [10,20,6])
        precondition(rows.map { Int(($0.averageRate! * 10).rounded()) } == [240,100,167])
        precondition(omlxStatus.mtpAccepted == 140 && omlxStatus.mtpGenerated == 200)
        let tile = PerformanceTile(samples: rows, latest: rows[0], copy: { _ in }, rowLimit: .constant(1))
        precondition(tile.visibleSamples.count == 1 && tile.values(rows[0]).count == 6)
        precondition(rows.map { Int(($0.estimatedWait! * 10).rounded()) } == [20,120,10])
        precondition(PerformanceSample(source: "oMLX", decode: 0.1, output: 30, elapsedSeconds: 400).estimatedWait == nil)
        precondition(PerformanceSample(source: "oMLX", decode: 42, output: 20, elapsedSeconds: 0.1).estimatedWait == nil)
        precondition(tile.copiedTable.split(separator: "\n").count == 5)
        precondition(tile.copiedTable.contains("10:00:25") && tile.copiedTable.contains("10:00:10"))
        var missingTime = rows[0]
        missingTime.elapsedSeconds = 0
        precondition(missingTime.averageRate == nil)
        missingTime.elapsedSeconds = nil
        precondition(tile.values(missingTime).last == "—")
        print("OK: oMLX request duration, decode, average, overlapping completions and clipboard")
        let mockSensors = [
            "TCMz": 116.0, "Tg0D": 103, "Tp01": 49, "Tp05": 51, "Tp09": 40,
            "Te05": 0, "Tg0G": 44, "Tg0H": 46, "Tg0K": Double.nan, "Tg0L": 140
        ]
        let temperature = MacChipTemperature.read(chip: "Apple M4") { mockSensors[$0] }
        precondition(temperature.cpu == 50 && temperature.gpu == 45)
        let noTemperature = MacChipTemperature.read(chip: "Apple M2") { _ in fatalError("Unknown sensor map") }
        precondition(noTemperature.cpu == nil && noTemperature.gpu == nil)
        let oneSensor = MacChipTemperature.read(chip: "Apple M4") { $0 == "Tp01" ? 57 : nil }
        precondition(oneSensor.cpu == nil && oneSensor.gpu == nil)
        print("OK: identified M4 sensors, invalid readings, and missing sensor maps")
        try """
        statistics draft-mtp: #gen tokens = 40, #acc tokens = 0
        slot print_timing: id 0 | task 18 | draft acceptance = 0.75000 (  150 accepted /   200 generated), mean len = 3.00
        prompt eval time = 123.00 ms / 50 tokens (2.46 ms per token, 406.50 tokens per second)
               eval time = 300.00 ms / 12 tokens (25.00 ms per token, 40.00 tokens per second)
        """.write(to: sampleLog, atomically: true, encoding: .utf8)
        await desktop.refresh()
        try await wait { !desktop.updating && desktop.snapshot.samples?.first?.source == "llama.cpp" }
        precondition(desktop.snapshot.draftGenerated == 200 && desktop.snapshot.draftAccepted == 150)
        precondition(desktop.snapshot.mtpGenerated == 40 && desktop.snapshot.mtpAccepted == 0)
        precondition(desktop.snapshot.samples?.first?.decode == 40 && desktop.snapshot.samples?.first?.prefill == 406.5)
        precondition(desktop.snapshot.samples?.first?.ttft == nil)
        var running = desktop.snapshot
        running.state = "ready"
        running.running_engine = "mtp"
        running.runningSpeculation = "draft-mtp,ngram-cache"
        precondition(running.mtpRuntime.tone == .neutral)
        precondition(running.dflashRuntime.text == tr("dflash.runtime.llama"))
        running.mtpAccepted = 3
        running.mtpGenerated = 10
        precondition(running.mtpRuntime.tone == .confirmed)
        running.runningSpeculation = "draft-mtp"
        running.mtpAccepted = 0
        precondition(running.mtpRuntime.tone == .neutral)
        running.mtpAccepted = nil
        running.mtpGenerated = nil
        precondition(running.mtpRuntime.tone == .confirmed)
        running.runningSpeculation = "draft-mtp,ngram-cache"
        precondition(running.mtpRuntime.text == tr("mtp.runtime.no-stats"))
        running.runningSpeculation = "none"
        precondition(running.mtpRuntime.text == tr("mtp.runtime.plain"))
        running.running_engine = "splash"
        precondition(running.mtpRuntime.text == tr("mtp.runtime.splash"))
        precondition(running.accelerationRuntime.text == tr("dflash.runtime.unknown"))
        running.dflashAccepted = 0
        running.dflashGenerated = 0
        precondition(running.accelerationRuntime.text == tr("dflash.runtime.wait"))
        running.dflashGenerated = 10
        precondition(running.accelerationRuntime.tone == .neutral)
        running.dflashAccepted = 4
        precondition(running.accelerationRuntime.tone == .confirmed)
        running.runningVision = false
        precondition(running.imageSupport.tone == .warning)
        var plain = Snapshot()
        plain.model = "ok"; plain.claude = "ok"; plain.engine_bin = "missing"; plain.engine = "llama"
        plain.model_path = "/tmp/Muse.gguf"; plain.llamaAvailable = false; plain.splashAvailable = true; plain.draft = false
        precondition(plain.missing(.llama) && plain.missing(.mtp) && !plain.missing(.splash) && plain.needsSetup(.splash))
        plain.visionUnread = true
        precondition(plain.imageSupport.text == tr("vision.projector.unread") && plain.imageSupport.tone == .warning)
        await MainActor.run {
            let desktop = Desktop()
            desktop.snapshot = plain
            desktop.launchProject(restart: false)
            precondition(desktop.engineSetup?.engine == .llama && desktop.feedback == nil)
            desktop.engineSetup = nil
            desktop.snapshot.windows = 1
            desktop.launchProject(restart: false)
            precondition(desktop.engineSetup == nil && desktop.feedback == tr("problem.dependency"))
        }
        running.runningVision = true
        precondition(running.imageSupport.tone == .confirmed)
        running.visionRestartNeeded = true
        precondition(running.needsRestart && running.imageSupport.text == tr("vision.restart"))
        running.state = "starting"
        precondition(running.accelerationRuntime.text == tr("dflash.runtime.loading"))
        running.state = "stopped"
        running.engine = "splash"
        running.draft = true
        precondition(running.accelerationRuntime.text == tr("dflash.runtime.stopped"))
        running.state = "ready"
        running.running_engine = "mtp"
        running.runningSpeculation = "draft-mtp"
        running.draftGenerated = nil
        running.draftAccepted = nil
        running.mtpFailure = "head"
        precondition(running.mtpRuntime.tone == .warning)
        running.state = "busy"
        precondition(running.mtpRuntime.text == tr("runtime.unavailable"))
        let liveAccess = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: root.appendingPathComponent("session-status.json")))
        precondition(liveAccess.permission == "inherit")
        precondition(liveAccess.sessionWindows.count == 3)
        precondition(liveAccess.sessionWindows.contains { $0.launchPermission == "auto" && $0.permissionLabel == tr("mode.auto") })
        precondition(liveAccess.sessionWindows.contains { $0.launchPermission == "bypassPermissions" })
        precondition(liveAccess.sessionWindows.contains { $0.launchPermission == nil })
        precondition(liveAccess.sessionWindows.allSatisfy { $0.folder == root.path })
        print("OK: status, queued refresh, Splash cache and concurrent requests, llama.cpp timings")
        let invalid = PreferencesCopy(original, recent: ["relative"])
        do { try invalid.validate(); fatalError("invalid backup") } catch {}
        precondition(!Desktop.redact("Authorization: Bearer secret123").contains("secret123"))
        let fakeKey = String(repeating: "a", count: 48)
        precondition(!Desktop.redact("Authorization: Bearer " + fakeKey).contains(fakeKey))
        print("OK: desktop snapshot, plan, memory, port, context, restore and redaction")
        print("OK: search, manual selection, install, failure, cancellation, retry, 12 steps")
    }
}

import XCTest
@testable import AgyQuotaCore

final class AgyQuotaCoreTests: XCTestCase {
    private var tempRoot: URL!
    private var paths: AppPaths!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgyQuotaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        paths = AppPaths(
            appSupportDir: tempRoot.appendingPathComponent("support", isDirectory: true),
            cliSettingsFile: tempRoot.appendingPathComponent("cli/settings.json", isDirectory: false),
            cliBrainDir: tempRoot.appendingPathComponent("cli/brain", isDirectory: true),
            orcaChatBrainDir: tempRoot.appendingPathComponent("orca/brain", isDirectory: true),
            desktopBrainDir: tempRoot.appendingPathComponent("desktop/brain", isDirectory: true),
            cliLogDir: tempRoot.appendingPathComponent("cli/log", isDirectory: true),
            orcaChatLogDir: tempRoot.appendingPathComponent("orca/log", isDirectory: true),
            launchAgentPlist: tempRoot.appendingPathComponent("LaunchAgents/test.plist", isDirectory: false)
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testModelClassifier() {
        XCTAssertEqual(ModelClassifier.classify("gemini-4-neon-medium"), .geminiPro)
        XCTAssertEqual(ModelClassifier.classify("gemini-pro-orchestrator-neon"), .geminiPro)
        XCTAssertEqual(ModelClassifier.classify("gemini-3.8-flash-high"), .geminiFlash)
        XCTAssertEqual(ModelClassifier.classify("claude-opus-5-5-medium"), .partner)
        XCTAssertEqual(ModelClassifier.classify("gpt-oss-120b-medium"), .partner)
        XCTAssertEqual(ModelClassifier.classify("custom-unknown"), .other)
    }

    func testRealSchemaBucketsIdleFullAndPaceMetrics() throws {
        let store = QuotaStore(paths: paths)
        // 与实机捕获时间戳一致：2026-11-28T21:48:06.325Z
        let now = try XCTUnwrap(QuotaStore.parseISO8601("2026-11-28T21:48:06.325Z"))

        let realPayload = """
        {
          "email": "demo-user@example.com",
          "plan_tier": "Google AI Pro",
          "version": "1.5.18",
          "model": { "display_name": "Orchestrator (Carbon)" },
          "quota": {
            "3p-5h": {
              "remaining_fraction": 1.0,
              "reset_time": "1970-01-01T00:00:00.000Z",
              "reset_in_seconds": 0,
              "disabled": false
            },
            "3p-weekly": {
              "remaining_fraction": 1.0,
              "reset_time": "1970-01-01T00:00:00.000Z",
              "reset_in_seconds": 0,
              "disabled": false
            },
            "gemini-5h": {
              "remaining_fraction": 0.14087313,
              "reset_time": "2026-11-29T01:36:19.000Z",
              "reset_in_seconds": 13692,
              "disabled": false
            },
            "gemini-weekly": {
              "remaining_fraction": 0.78069055,
              "reset_time": "2026-12-05T20:36:19.000Z",
              "reset_in_seconds": 600492,
              "disabled": false
            }
          }
        }
        """

        let res = try XCTUnwrap(try store.ingestStatusLinePayload(Data(realPayload.utf8), now: now))
        let account = res.accountState
        XCTAssertEqual(account.compactTierLabel, "AI Pro")

        let c5 = try XCTUnwrap(account.bucket(pool: .claudeGPT, window: .fiveHour))
        let c7 = try XCTUnwrap(account.bucket(pool: .claudeGPT, window: .sevenDay))
        let g5 = try XCTUnwrap(account.bucket(pool: .gemini, window: .fiveHour))
        let g7 = try XCTUnwrap(account.bucket(pool: .gemini, window: .sevenDay))

        // 3p 满额待机（1970-01-01 哨兵值）不得误判为已到期
        XCTAssertTrue(c5.isIdleFullWindow)
        XCTAssertTrue(c7.isIdleFullWindow)
        XCTAssertFalse(c5.isResetWindowExpired(at: now))
        XCTAssertFalse(c7.isResetWindowExpired(at: now))
        XCTAssertEqual(c5.remainingPercent ?? -1, 100.0, accuracy: 0.01)
        XCTAssertNil(c5.paceRemainingFraction(at: now))

        // Gemini 5h / 7d 归类与 Pace 剩余时间比例校验
        XCTAssertFalse(g5.isIdleFullWindow)
        XCTAssertFalse(g5.isResetWindowExpired(at: now))
        XCTAssertEqual(g5.remainingPercent ?? -1, 14.087313, accuracy: 0.001)
        XCTAssertEqual(g7.remainingPercent ?? -1, 78.069055, accuracy: 0.001)

        let pace5h = try XCTUnwrap(g5.paceRemainingFraction(at: now))
        let pace7d = try XCTUnwrap(g7.paceRemainingFraction(at: now))
        XCTAssertEqual(pace5h, 13692.675 / 18000.0, accuracy: 0.002)
        XCTAssertEqual(pace7d, 600492.675 / 604800.0, accuracy: 0.002)

        // 圆环指标策略校验
        let lowest = account.ringMetrics(preference: .lowest, at: now)
        XCTAssertEqual(lowest.pct5h ?? -1, 14.087313, accuracy: 0.001)
        XCTAssertEqual(lowest.pct7d ?? -1, 78.069055, accuracy: 0.001)

        let claudeOnly = account.ringMetrics(preference: .claudeGPTOnly, at: now)
        XCTAssertEqual(claudeOnly.pct5h ?? -1, 100.0, accuracy: 0.001)
        XCTAssertEqual(claudeOnly.pct7d ?? -1, 100.0, accuracy: 0.001)

        let geminiOnly = account.ringMetrics(preference: .geminiOnly, at: now)
        XCTAssertEqual(geminiOnly.pct5h ?? -1, 14.087313, accuracy: 0.001)
        XCTAssertEqual(geminiOnly.pct7d ?? -1, 78.069055, accuracy: 0.001)

        // 旧版快照中若已落地了 1970-01-01 Date，同样应被识别为满额待机
        let legacyIdleBucket = QuotaBucketSnapshot(
            id: "3p-5h",
            displayName: "5 小时滚动限额",
            remainingFraction: 1.0,
            resetTime: Date(timeIntervalSince1970: 0),
            resetInSecondsAtCapture: 0,
            disabled: false
        )
        XCTAssertTrue(legacyIdleBucket.isIdleFullWindow)
        XCTAssertFalse(legacyIdleBucket.isResetWindowExpired(at: now))
    }

    func testLegacyV1ConfigBackwardCompatibility() throws {
        try paths.ensureAppSupportDirectory()
        let v1JSON = """
        {
          "appendQuotaToStatusLine" : false,
          "criticalThresholdPercent" : 10,
          "maskEmail" : true,
          "menuBarDisplayMode" : "auto",
          "notificationsEnabled" : true,
          "notifyOnReset" : false,
          "refreshIntervalSeconds" : 15,
          "upstreamStatusLineCommand" : "node /example/custom-statusline.js",
          "warningThresholdPercent" : 25
        }
        """
        try v1JSON.write(to: paths.configFile, atomically: true, encoding: .utf8)

        let store = QuotaStore(paths: paths)
        let cfg = store.loadConfig()
        XCTAssertEqual(cfg.upstreamStatusLineCommand, "node /example/custom-statusline.js")
        XCTAssertEqual(cfg.forwardUpstreamStatusLine, false)
        XCTAssertEqual(cfg.ringStyle, .splitHalf)
        XCTAssertEqual(cfg.ringPoolPreference, .lowest)
        XCTAssertNil(cfg.pinnedRingAccountEmail)
        XCTAssertEqual(cfg.showPaceMarker, true)
        XCTAssertEqual(cfg.maskEmail, true)
        XCTAssertEqual(cfg.notifyOnReset, false)
        XCTAssertEqual(cfg.warningThresholdPercent, 25)
        XCTAssertEqual(cfg.refreshIntervalSeconds, 15)
    }

    func testAppPathsGeneralizedDefaults() {
        XCTAssertTrue(AppPaths.defaultUpstreamCommand.isEmpty)
        XCTAssertEqual(AppPaths.launchAgentLabel, "io.github.rakanrkk.agy-quota-monitor")
        XCTAssertTrue(AppPaths.defaultAppInstallPath.hasSuffix("AgyQuotaMonitor.app"))
        XCTAssertTrue(AppPaths.defaultWrapperInstallPath.hasSuffix("/Contents/Helpers/agy-quota-statusline"))
    }

    func testQuotaIngestAndEmptyQuotaPreservation() throws {
        let store = QuotaStore(paths: paths)
        let t0 = Date(timeIntervalSince1970: 1_764_360_000)

        let fullPayload = """
        {
          "email": "user@example.com",
          "plan_tier": "Pro",
          "version": "1.5.18",
          "model": { "id": "gemini-4-neon-medium", "display_name": "Gemini 4 Neon (Medium)" },
          "cost": { "total_usd": 0.42 },
          "quota": {
            "gemini-weekly": {
              "remaining_fraction": 0.84,
              "reset_time": "2026-12-05T08:00:00Z",
              "reset_in_seconds": 500000
            },
            "gemini-5h": {
              "remaining_fraction": 0.65,
              "reset_time": "2026-11-29T08:00:00.123Z",
              "reset_in_seconds": 14400
            }
          }
        }
        """

        let res1 = try store.ingestStatusLinePayload(Data(fullPayload.utf8), now: t0)
        XCTAssertNotNil(res1)
        XCTAssertEqual(res1?.hasQuotaBuckets, true)
        XCTAssertEqual(res1?.email, "user@example.com")
        XCTAssertEqual(res1?.accountState.buckets.count, 2)
        XCTAssertEqual(res1?.accountState.planTier, "Pro")

        // 第二次收到空 quota 时绝不能覆盖已有 buckets
        let emptyQuotaPayload = """
        {
          "email": "user@example.com",
          "plan_tier": "Pro",
          "version": "1.5.19",
          "quota": {}
        }
        """
        let t1 = t0.addingTimeInterval(60)
        let res2 = try store.ingestStatusLinePayload(Data(emptyQuotaPayload.utf8), now: t1)
        XCTAssertEqual(res2?.hasQuotaBuckets, false)
        XCTAssertEqual(res2?.accountState.buckets.count, 2)
        XCTAssertEqual(res2?.accountState.capturedAt, t0)
        XCTAssertEqual(res2?.accountState.lastSeenAt, t1)
        XCTAssertEqual(res2?.accountState.cliVersion, "1.5.19")

        // 历史去重：同一数值在 1 分钟内不重复写，变动 >= 0.001 才追加
        let history1 = store.loadHistory(now: t1)
        XCTAssertEqual(history1.count, 2)

        let changedPayload = fullPayload.replacingOccurrences(of: "0.65", with: "0.60")
        _ = try store.ingestStatusLinePayload(Data(changedPayload.utf8), now: t0.addingTimeInterval(90))
        let history2 = store.loadHistory(now: t0.addingTimeInterval(90))
        XCTAssertEqual(history2.count, 3)
    }

    func testMultiAccountLogDetectionAcrossDirsAndRemoval() throws {
        try FileManager.default.createDirectory(at: paths.cliLogDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.orcaChatLogDir, withIntermediateDirectories: true)

        let cliLog = paths.cliLogDir.appendingPathComponent("cli-20261129_051000.log")
        try "I1129 05:10:00.000 1 server_oauth.go:221] applyAuthResult: email=cli-user@example.com, authMethod=consumer\n"
            .write(to: cliLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -120)], ofItemAtPath: cliLog.path)

        let orcaLog = paths.orcaChatLogDir.appendingPathComponent("acp-server-20261129_051500.log")
        try "I1129 05:15:00.000 1 server_oauth.go:221] applyAuthResult: email=orca-user@example.com, authMethod=consumer\n"
            .write(to: orcaLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10)], ofItemAtPath: orcaLog.path)

        let store = QuotaStore(paths: paths)
        XCTAssertEqual(store.detectActiveEmailFromLogs(), "orca-user@example.com")

        // payload 不含 email 时自动回落到最新日志账号
        let noEmailPayload = """
        {
          "quota": {
            "gemini-weekly": { "remaining_fraction": 0.9 }
          }
        }
        """
        let res = try store.ingestStatusLinePayload(Data(noEmailPayload.utf8), now: Date())
        XCTAssertEqual(res?.email, "orca-user@example.com")

        // 另一账号写入与删除
        let secondAccountPayload = """
        {
          "email": "second@example.com",
          "quota": {
            "gemini-weekly": { "remaining_fraction": 0.5 }
          }
        }
        """
        _ = try store.ingestStatusLinePayload(Data(secondAccountPayload.utf8), now: Date())
        XCTAssertEqual(store.loadOfficialQuota().accounts.count, 2)

        try store.removeAccount(email: "second@example.com")
        let afterDelete = store.loadOfficialQuota()
        XCTAssertEqual(afterDelete.accounts.count, 1)
        XCTAssertEqual(afterDelete.activeEmail, "orca-user@example.com")
    }

    func testTranscriptScannerIncrementalAndOrcaChatDir() async throws {
        let cliLogs = paths.cliBrainDir
            .appendingPathComponent("conv-1/.system_generated/logs", isDirectory: true)
        let orcaLogs = paths.orcaChatBrainDir
            .appendingPathComponent("conv-orca/.system_generated/logs", isDirectory: true)
        let desktopLogs = paths.desktopBrainDir
            .appendingPathComponent("conv-2/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: cliLogs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: orcaLogs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopLogs, withIntermediateDirectories: true)

        let now = Date()
        let tsRecent1 = QuotaStore.formatISO8601(now.addingTimeInterval(-1800))
        let tsRecent2 = QuotaStore.formatISO8601(now.addingTimeInterval(-600))
        let tsOld = QuotaStore.formatISO8601(now.addingTimeInterval(-2 * 86400))

        let cliTranscript = cliLogs.appendingPathComponent("transcript.jsonl")
        let cliLines = [
            "{\"step_index\":0,\"type\":\"USER_INPUT\",\"content\":\"hi\"}",
            "{\"step_index\":1,\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(tsRecent1)\",\"model\":\"gemini-4-neon-medium\",\"input_tokens\":1000,\"cache_read_tokens\":400,\"output_tokens\":200}"
        ].joined(separator: "\n") + "\n"
        try cliLines.write(to: cliTranscript, atomically: true, encoding: .utf8)

        let orcaTranscript = orcaLogs.appendingPathComponent("transcript.jsonl")
        try "{\"step_index\":0,\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(tsRecent1)\",\"model\":\"gemini-4-neon-high\",\"input_tokens\":300,\"cache_read_tokens\":100,\"output_tokens\":50}\n"
            .write(to: orcaTranscript, atomically: true, encoding: .utf8)

        let desktopTranscript = desktopLogs.appendingPathComponent("transcript.jsonl")
        try "{\"step_index\":0,\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(tsOld)\",\"model\":\"claude-opus-5-5-medium\",\"input_tokens\":2000,\"cache_read_tokens\":1000,\"output_tokens\":500}\n"
            .write(to: desktopTranscript, atomically: true, encoding: .utf8)

        let scanner = TranscriptScanner(paths: paths)
        let snap1 = await scanner.scan(now: now, calibrationDate: now.addingTimeInterval(-1000))

        XCTAssertEqual(snap1.scannedFilesCount, 3)
        XCTAssertEqual(snap1.last5Hours.invocations, 2)
        XCTAssertEqual(snap1.last5Hours.freshInputTokens, 1300)
        XCTAssertEqual(snap1.last5Hours.cacheReadTokens, 500)
        XCTAssertEqual(snap1.last5Hours.inputTokens, 1800)
        XCTAssertEqual(snap1.last5Hours.outputTokens, 250)
        XCTAssertEqual(snap1.last5Hours.totalTokens, 2050)
        XCTAssertEqual(snap1.last5Hours.cacheHitRate, 500.0 / 1800.0, accuracy: 0.0001)
        XCTAssertEqual(snap1.last7Days.invocations, 3)
        XCTAssertEqual(snap1.last7Days.bySource[.orcaCLI]?.invocations, 2)
        XCTAssertEqual(snap1.last7Days.bySource[.desktopApp]?.invocations, 1)
        XCTAssertEqual(snap1.sinceCalibration?.invocations, 0)

        // 追加新行后验证增量读取生效
        let appendedLine = "{\"step_index\":2,\"type\":\"PLANNER_RESPONSE\",\"created_at\":\"\(tsRecent2)\",\"model\":\"gemini-3.8-flash-high\",\"input_tokens\":500,\"cache_read_tokens\":250,\"output_tokens\":100}\n"
        let handle = try FileHandle(forWritingTo: cliTranscript)
        try handle.seekToEnd()
        handle.write(Data(appendedLine.utf8))
        try handle.close()

        let snap2 = await scanner.scan(now: now, calibrationDate: now.addingTimeInterval(-1000))
        XCTAssertEqual(snap2.last5Hours.invocations, 3)
        XCTAssertEqual(snap2.last5Hours.byGroup[.geminiFlash]?.invocations, 1)
        XCTAssertEqual(snap2.sinceCalibration?.invocations, 1)
    }

    func testStatusLineInstallerBackupInstallAndRestore() throws {
        try FileManager.default.createDirectory(
            at: paths.cliSettingsFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let initialSettings = """
        {
          "model": "Orchestrator (Carbon)",
          "statusLine": {
            "command": "node /example/custom-statusline.js",
            "type": "command"
          },
          "trustedWorkspaces": [
            "/Users/example"
          ]
        }
        """
        try initialSettings.write(to: paths.cliSettingsFile, atomically: true, encoding: .utf8)

        let installer = StatusLineInstaller(paths: paths)
        XCTAssertEqual(
            installer.inspectStatus(wrapperPath: "/app/agy-quota-statusline"),
            .notInstalled(currentCommand: "node /example/custom-statusline.js")
        )

        try installer.installWrapper(wrapperPath: "/app/agy-quota-statusline")
        XCTAssertEqual(
            installer.inspectStatus(wrapperPath: "/app/agy-quota-statusline"),
            .installed(upstreamCommand: "node /example/custom-statusline.js")
        )

        try installer.installWrapper(wrapperPath: "/app/agy-quota-statusline")
        XCTAssertEqual(
            installer.inspectStatus(wrapperPath: "/app/agy-quota-statusline"),
            .installed(upstreamCommand: "node /example/custom-statusline.js")
        )

        let settingsDirFiles = try FileManager.default.contentsOfDirectory(
            atPath: paths.cliSettingsFile.deletingLastPathComponent().path
        )
        XCTAssertTrue(settingsDirFiles.contains { $0.hasPrefix("settings.json.bak-agy-quota-") })

        let installedObj = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.cliSettingsFile)) as? [String: Any]
        XCTAssertEqual(installedObj?["model"] as? String, "Orchestrator (Carbon)")

        let restored = try installer.restoreUpstream(wrapperPath: "/app/agy-quota-statusline")
        XCTAssertEqual(restored, "node /example/custom-statusline.js")
        XCTAssertEqual(
            installer.inspectStatus(wrapperPath: "/app/agy-quota-statusline"),
            .notInstalled(currentCommand: "node /example/custom-statusline.js")
        )
    }

    func testHeadlessQuotaRefresherCapturesAndShutsDownCleanly() async throws {
        // 准备信任工作区配置
        let trustedDir = tempRoot.appendingPathComponent("trusted-ws", isDirectory: true)
        try FileManager.default.createDirectory(at: trustedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: paths.cliSettingsFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let settingsJSON = """
        {
          "trustedWorkspaces": ["\(trustedDir.path)"]
        }
        """
        try settingsJSON.write(to: paths.cliSettingsFile, atomically: true, encoding: .utf8)

        // 构造模拟 agy 脚本：验证当前目录为 trustedDir，写入新快照后等待 Ctrl+D 优雅退出
        let mockAgy = tempRoot.appendingPathComponent("mock-agy.sh")
        let pwdRecord = tempRoot.appendingPathComponent("mock-pwd.txt")
        let script = """
        #!/bin/sh
        pwd > "\(pwdRecord.path)"
        sleep 0.15
        NOW_ISO=$(python3 -c "from datetime import datetime, timezone; print(datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z')")
        cat > "$AGY_QUOTA_DATA_DIR/official-quota.json" <<EOF
        {
          "activeEmail": "headless@example.com",
          "schemaVersion": 1,
          "accounts": {
            "headless@example.com": {
              "email": "headless@example.com",
              "planTier": "Google AI Pro",
              "capturedAt": "$NOW_ISO",
              "lastSeenAt": "$NOW_ISO",
              "buckets": [
                {
                  "id": "gemini-5h",
                  "displayName": "Gemini 5h",
                  "remainingFraction": 0.62,
                  "resetTime": "2099-01-01T00:00:00.000Z",
                  "disabled": false
                }
              ]
            }
          }
        }
        EOF
        # 阻塞读取 stdin，直到收到 Ctrl+D / EOF 退出
        cat >/dev/null
        """
        try script.write(to: mockAgy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockAgy.path)

        let refresher = HeadlessQuotaRefresher(paths: paths, executableOverride: mockAgy)
        XCTAssertEqual(refresher.resolveTrustedWorkingDirectory().standardizedFileURL.path, trustedDir.standardizedFileURL.path)

        let result = try await refresher.refresh(timeoutSeconds: 5.0)
        XCTAssertEqual(result.email, "headless@example.com")
        XCTAssertEqual(result.account.compactTierLabel, "AI Pro")
        XCTAssertEqual(result.account.bucket(pool: .gemini, window: .fiveHour)?.remainingPercent ?? -1, 62.0, accuracy: 0.01)
        XCTAssertLessThan(result.elapsedSeconds, 4.0)

        let recordedPwd = try String(contentsOf: pwdRecord, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(URL(fileURLWithPath: recordedPwd).resolvingSymlinksInPath().path, trustedDir.resolvingSymlinksInPath().path)
    }

    func testAutoRefreshCoordinatorDebounceCooldownAndIdleSilence() {
        var coord = AutoRefreshCoordinator(debounceSeconds: 15, maxDeferSeconds: 60)
        let t0 = Date(timeIntervalSince1970: 1_764_400_000)

        // 1. 首次建立基线，不触发启动刷新
        coord.observeUsage(latestEventTimestamp: t0.addingTimeInterval(-300), at: t0)
        XCTAssertFalse(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: t0.addingTimeInterval(30)))

        // 2. 无新事件（空闲），持续静默不触发
        coord.observeUsage(latestEventTimestamp: t0.addingTimeInterval(-300), at: t0.addingTimeInterval(60))
        XCTAssertFalse(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: t0.addingTimeInterval(120)))

        // 3. 检测到新调用后，15s 防抖期内不触发，满 15s 触发
        let tCall1 = t0.addingTimeInterval(200)
        coord.observeUsage(latestEventTimestamp: tCall1, at: tCall1)
        XCTAssertFalse(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: tCall1.addingTimeInterval(10)))
        XCTAssertTrue(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: tCall1.addingTimeInterval(15)))

        // 4. 触发后进入冷却期（180s），冷却期内有新调用暂不触发，冷却结束立即允许
        coord.markRefreshStarted(at: tCall1.addingTimeInterval(15))
        let tCall2 = tCall1.addingTimeInterval(60)
        coord.observeUsage(latestEventTimestamp: tCall2, at: tCall2)
        XCTAssertFalse(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: tCall2.addingTimeInterval(20)))
        XCTAssertTrue(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: tCall1.addingTimeInterval(15 + 180)))

        // 5. 关闭开关或正在刷新时不触发
        XCTAssertFalse(coord.shouldTrigger(enabled: false, cooldownSeconds: 180, isSyncing: false, at: tCall1.addingTimeInterval(400)))
        XCTAssertFalse(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: true, at: tCall1.addingTimeInterval(400)))

        // 6. 连续高频调用超过 maxDeferSeconds(60s) 时，不再无限延后
        coord.markRefreshStarted(at: tCall1.addingTimeInterval(500))
        let burstStart = tCall1.addingTimeInterval(800)
        for step in 0...6 {
            let ts = burstStart.addingTimeInterval(Double(step) * 10.0)
            coord.observeUsage(latestEventTimestamp: ts, at: ts)
        }
        // 距最后一次调用才过 5s (<15s)，但距首次待处理已满 65s (>=60s)，应放行
        XCTAssertTrue(coord.shouldTrigger(enabled: true, cooldownSeconds: 180, isSyncing: false, at: burstStart.addingTimeInterval(65)))
    }

    func testLogAuthTimestampIgnoresHeartbeatMtimeDrift() throws {
        try FileManager.default.createDirectory(at: paths.cliLogDir, withIntermediateDirectories: true)

        // 旧会话文件：05:10 鉴权为 old@example.com，但 07:26 写了心跳日志导致文件 mtime 最新
        let oldSessionLog = paths.cliLogDir.appendingPathComponent("acp-server-20261129_051000-1001.log")
        let oldContent = """
        I1129 05:10:00.123456      42 server_oauth.go:221] applyAuthResult: email=old-session@example.com, authMethod=consumer
        I1129 07:26:39.000000     100 runner.go:507] Monitor heartbeat
        """
        try oldContent.write(to: oldSessionLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: oldSessionLog.path)

        // 新登录文件：07:25 鉴权为 newer-login@example.com，但文件 mtime 比旧会话早 5 分钟
        let newerLoginLog = paths.cliLogDir.appendingPathComponent("cli-20261129_072558.log")
        let newerContent = """
        I1129 07:25:58.656255     331 server_oauth.go:221] applyAuthResult: email=newer-login@example.com, authMethod=consumer
        """
        try newerContent.write(to: newerLoginLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -300)], ofItemAtPath: newerLoginLog.path)

        let store = QuotaStore(paths: paths)
        let detected = try XCTUnwrap(store.detectLatestActiveEmailFromLogs())
        XCTAssertEqual(detected.email, "newer-login@example.com")
    }
}

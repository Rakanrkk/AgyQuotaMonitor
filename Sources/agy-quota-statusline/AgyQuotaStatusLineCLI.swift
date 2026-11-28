import Foundation
import AgyQuotaCore

@main
struct AgyQuotaStatusLineCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let paths = AppPaths()

        if let first = args.first {
            switch first {
            case "--install":
                await handleInstall(paths: paths, customWrapperPath: args.dropFirst().first)
                return
            case "--restore":
                handleRestore(paths: paths)
                return
            case "--self-check":
                await handleSelfCheck(paths: paths)
                return
            case "--refresh":
                await handleRefresh(paths: paths)
                return
            case "--help", "-h":
                printUsage()
                return
            default:
                break
            }
        }

        runStatusLineCollector(paths: paths)
    }

    private static func printUsage() {
        let msg = """
        agy-quota-statusline — Antigravity statusLine 额度采集器
        用法：
          (stdin JSON)               读取 agy statusLine 推送的 JSON 并写入本地快照
          --install [wrapperPath]    备份 ~/.gemini/antigravity-cli/settings.json 并接入采集器
          --restore                  还原为原上游 statusLine 配置
          --self-check               检查本地快照、活跃账号与近 8 天本地 transcript 统计
          --refresh                  无窗口 Headless 刷新一次当前 agy 账号额度快照
        """
        print(msg)
    }

    private static func handleInstall(paths: AppPaths, customWrapperPath: String?) async {
        let wrapperPath = customWrapperPath ?? resolveSelfWrapperPath() ?? AppPaths.defaultWrapperInstallPath
        let installer = StatusLineInstaller(paths: paths)
        do {
            try installer.installWrapper(wrapperPath: wrapperPath)
            let status = installer.inspectStatus(wrapperPath: wrapperPath)
            print("已备份并写入 settings.json：\(status)")
        } catch {
            fputs("安装失败：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    /// 未显式指定安装路径时，优先使用当前可执行文件自身的绝对路径，
    /// 便于把 agy-quota-statusline 放在任意目录（如 ~/Applications）也能一键安装。
    private static func resolveSelfWrapperPath() -> String? {
        let fm = FileManager.default

        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path,
           (exe as NSString).lastPathComponent == "agy-quota-statusline",
           fm.fileExists(atPath: exe) {
            return exe
        }

        guard let argv0 = CommandLine.arguments.first, !argv0.isEmpty else { return nil }
        let resolved = URL(fileURLWithPath: argv0, relativeTo: URL(fileURLWithPath: fm.currentDirectoryPath))
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        guard (resolved as NSString).lastPathComponent == "agy-quota-statusline",
              fm.fileExists(atPath: resolved) else {
            return nil
        }
        return resolved
    }

    private static func handleRestore(paths: AppPaths) {
        let installer = StatusLineInstaller(paths: paths)
        do {
            let restored = try installer.restoreUpstream()
            if let restored {
                print("已恢复上游 statusLine：\(restored)")
            } else {
                print("未记录上游命令，已从 settings.json 移除 statusLine 配置")
            }
        } catch {
            fputs("还原失败：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func handleRefresh(paths: AppPaths) async {
        let refresher = HeadlessQuotaRefresher(paths: paths)
        do {
            let result = try await refresher.refresh(timeoutSeconds: 15.0)
            let now = Date()
            let g5 = formatBucketSummary(result.account.bucket(pool: .gemini, window: .fiveHour), now: now)
            let g7 = formatBucketSummary(result.account.bucket(pool: .gemini, window: .sevenDay), now: now)
            let c5 = formatBucketSummary(result.account.bucket(pool: .claudeGPT, window: .fiveHour), now: now)
            let c7 = formatBucketSummary(result.account.bucket(pool: .claudeGPT, window: .sevenDay), now: now)
            print("刷新成功 (\(String(format: "%.2fs", result.elapsedSeconds))): \(result.email) | Gemini(5h:\(g5), 7d:\(g7)) | Claude/GPT(5h:\(c5), 7d:\(c7))")
        } catch {
            fputs("刷新失败：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func handleSelfCheck(paths: AppPaths) async {
        let start = CFAbsoluteTimeGetCurrent()
        let now = Date()
        let store = QuotaStore(paths: paths)
        let installer = StatusLineInstaller(paths: paths)
        let scanner = TranscriptScanner(paths: paths)

        let official = store.loadOfficialQuota()
        let detected = store.detectLatestActiveEmailFromLogs()
        let activeEmail = detected?.email ?? official.activeEmail ?? "未识别"
        let calDate = official.activeEmail.flatMap { official.accounts[$0]?.capturedAt }
        let usage = await scanner.scan(now: now, calibrationDate: calDate)
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)

        print("=== AgyQuotaMonitor 本地自检 ===")
        print("最新活跃账号: \(activeEmail)")
        print("已记录快照账号数: \(official.accounts.count)")
        for account in official.accounts.values.sorted(by: { $0.lastSeenAt > $1.lastSeenAt }) {
            let tier = account.compactTierLabel ?? "-"
            let g5 = formatBucketSummary(account.bucket(pool: .gemini, window: .fiveHour), now: now)
            let g7 = formatBucketSummary(account.bucket(pool: .gemini, window: .sevenDay), now: now)
            let c5 = formatBucketSummary(account.bucket(pool: .claudeGPT, window: .fiveHour), now: now)
            let c7 = formatBucketSummary(account.bucket(pool: .claudeGPT, window: .sevenDay), now: now)
            print("  * \(account.email) [\(tier)] | Gemini(5h:\(g5), 7d:\(g7)) | Claude/GPT(5h:\(c5), 7d:\(c7))")
        }
        print("statusLine 状态: \(installer.inspectStatus())")
        print("扫描活跃 transcript 文件数: \(usage.scannedFilesCount)")
        print("近 5 小时: \(usage.last5Hours.invocations) 次调用 · \(Formatting.compactTokens(usage.last5Hours.totalTokens)) tokens (缓存命中 \(Formatting.percentString(usage.last5Hours.cacheHitRate * 100)))")
        print("近 7 天:   \(usage.last7Days.invocations) 次调用 · \(Formatting.compactTokens(usage.last7Days.totalTokens)) tokens")
        for src in UsageSource.allCases {
            if let s = usage.last7Days.bySource[src] {
                print("  - 来源 [\(src.rawValue)]: \(s.invocations) 次 · \(Formatting.compactTokens(s.totalTokens)) tokens")
            }
        }
        print("扫描总耗时: \(elapsedMs) ms")
    }

    private static func formatBucketSummary(_ bucket: QuotaBucketSnapshot?, now: Date) -> String {
        guard let bucket else { return "--" }
        if bucket.disabled { return "停用" }
        if bucket.isIdleFullWindow { return "100%(满额)" }
        if bucket.isResetWindowExpired(at: now) { return "已到期" }
        guard let pct = bucket.remainingPercent else { return "--" }
        if let reset = bucket.resetTime, bucket.hasValidResetTime {
            return "\(Formatting.percentString(pct))/\(Formatting.compactCountdown(to: reset, from: now))"
        }
        return Formatting.percentString(pct)
    }

    private static func runStatusLineCollector(paths: AppPaths) {
        let stdinData = FileHandle.standardInput.readDataToEndOfFile()
        let store = QuotaStore(paths: paths)
        let now = Date()

        let ingestResult = try? store.ingestStatusLinePayload(stdinData, now: now)
        let config = store.loadConfig()

        let upstreamCmd = config.upstreamStatusLineCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        var outputData = Data()

        // 默认关闭上游 statusLine 命令透传，避免每次刷新拉起额外进程；需要时可在设置页开启
        if config.forwardUpstreamStatusLine && !upstreamCmd.isEmpty {
            outputData = runUpstream(command: upstreamCmd, stdinData: stdinData, timeoutSeconds: 3.5)
        }

        if config.appendQuotaToStatusLine,
           let account = ingestResult?.accountState,
           let lowestPct = account.lowestActivePercent(at: now) {
            let activeBucket = account.buckets
                .filter { !$0.disabled && !$0.isResetWindowExpired(at: now) && $0.remainingPercent != nil }
                .min { ($0.remainingPercent ?? 100) < ($1.remainingPercent ?? 100) }
            let countdownPart: String
            if let bucket = activeBucket, !bucket.isIdleFullWindow, let reset = bucket.resetTime, bucket.hasValidResetTime {
                countdownPart = " (\(Formatting.compactCountdown(to: reset, from: now)))"
            } else {
                countdownPart = ""
            }
            let prefix = outputData.isEmpty ? "" : "\u{001B}[90m · "
            let badge = "\(prefix)\u{001B}[36m额度 \(Formatting.percentString(lowestPct))\(countdownPart)\u{001B}[0m"
            outputData.append(Data(badge.utf8))
        }

        if !outputData.isEmpty {
            FileHandle.standardOutput.write(outputData)
        }
    }

    private static func runUpstream(command: String, stdinData: Data, timeoutSeconds: TimeInterval) -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", command]

        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "\(home)/.local/bin",
            "\(home)/.local/share/mise/shims",
            "\(home)/.nvm/current/bin",
            "\(home)/.volta/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin"
        ]
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        let missingExtra = extraPaths.filter { !existingPath.split(separator: ":").contains(Substring($0)) }
        if !missingExtra.isEmpty {
            env["PATH"] = existingPath + ":" + missingExtra.joined(separator: ":")
        }
        proc.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            return Data()
        }

        DispatchQueue.global(qos: .userInitiated).async {
            if !stdinData.isEmpty {
                stdinPipe.fileHandleForWriting.write(stdinData)
            }
            try? stdinPipe.fileHandleForWriting.close()
        }

        final class DataHolder: @unchecked Sendable {
            var data = Data()
            let lock = NSLock()
            func set(_ d: Data) {
                lock.lock()
                data = d
                lock.unlock()
            }
            func get() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return data
            }
        }

        let holder = DataHolder()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let d = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            holder.set(d)
            readDone.signal()
        }

        let exitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            exitSem.signal()
        }

        if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            proc.terminate()
            _ = exitSem.wait(timeout: .now() + 0.3)
        }
        _ = readDone.wait(timeout: .now() + 0.3)
        return holder.get()
    }
}

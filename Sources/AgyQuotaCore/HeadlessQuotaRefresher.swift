import Darwin
import Foundation

/// 进程内 Headless PTY 刷新器：基于 Darwin posix_spawn (SETSID + 独立控制终端 PTY) 按需拉起本机 agy，
/// 捕获一次 statusLine 额度推送后立即发送 Ctrl+D 优雅退出（不弹窗、不发送 Prompt、无 multithreaded fork 风险）。
public struct HeadlessQuotaRefresher: Sendable {
    public struct RefreshResult: Sendable, Equatable {
        public let email: String
        public let account: AccountQuotaState
        public let elapsedSeconds: Double

        public init(email: String, account: AccountQuotaState, elapsedSeconds: Double) {
            self.email = email
            self.account = account
            self.elapsedSeconds = elapsedSeconds
        }
    }

    public enum RefreshError: LocalizedError, Sendable {
        case executableNotFound
        case ptyAllocationFailed(Int32)
        case launchFailed(String)
        case processExitedEarly(Int32)
        case timedOut(Double)

        public var errorDescription: String? {
            switch self {
            case .executableNotFound:
                return "未找到 agy 可执行文件，请确认已安装 agy CLI"
            case .ptyAllocationFailed(let code):
                return "无法创建本地伪终端（errno: \(code)）"
            case .launchFailed(let detail):
                return "启动 agy 失败：\(detail)"
            case .processExitedEarly(let code):
                return "agy 提前退出（退出码 \(code)），请检查登录状态"
            case .timedOut(let sec):
                return "刷新超时（\(Int(sec))s 未收到新快照），请确认网络或 agy 登录状态"
            }
        }
    }

    public let paths: AppPaths
    public let executableOverride: URL?
    public let wrapperPath: String

    public init(
        paths: AppPaths = AppPaths(),
        executableOverride: URL? = nil,
        wrapperPath: String = AppPaths.defaultWrapperInstallPath
    ) {
        self.paths = paths
        self.executableOverride = executableOverride
        self.wrapperPath = wrapperPath
    }

    /// 查找本机 agy 可执行文件路径
    public func resolveExecutable() -> URL? {
        if let executableOverride {
            return FileManager.default.isExecutableFile(atPath: executableOverride.path) ? executableOverride : nil
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/agy")
            }
        }

        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// 从 settings.json 读取已信任的工作目录，避免启动时卡在工作区信任提示
    public func resolveTrustedWorkingDirectory() -> URL {
        let fm = FileManager.default
        if let data = try? Data(contentsOf: paths.cliSettingsFile),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let workspaces = json["trustedWorkspaces"] as? [String] {
            for raw in workspaces {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: raw, isDirectory: &isDir), isDir.boolValue {
                    return URL(fileURLWithPath: raw, isDirectory: true)
                }
            }
        }
        return fm.homeDirectoryForCurrentUser
    }

    /// 在后台线程执行一次无窗口 Headless PTY 刷新，捕获新快照后立即发送 Ctrl+D 优雅退出
    public func refresh(timeoutSeconds: TimeInterval = 15.0) async throws -> RefreshResult {
        let paths = self.paths
        let executableOverride = self.executableOverride
        let wrapperPath = self.wrapperPath

        return try await Task.detached(priority: .userInitiated) {
            let refresher = HeadlessQuotaRefresher(
                paths: paths,
                executableOverride: executableOverride,
                wrapperPath: wrapperPath
            )
            return try refresher.runBlocking(timeoutSeconds: timeoutSeconds)
        }.value
    }

    private func runBlocking(timeoutSeconds: TimeInterval) throws -> RefreshResult {
        guard let executableURL = resolveExecutable() else {
            throw RefreshError.executableNotFound
        }

        if executableOverride == nil {
            let installer = StatusLineInstaller(paths: paths)
            switch installer.inspectStatus(wrapperPath: wrapperPath) {
            case .installed:
                break
            case .notInstalled, .missingSettings:
                try? installer.installWrapper(wrapperPath: wrapperPath)
            }
        }

        try paths.ensureAppSupportDirectory()

        // 1. 打开 PTY 主端并解锁从端路径（供子进程在 SETSID 后打开，自动获取控制终端 /dev/tty）
        let masterFD = Darwin.posix_openpt(O_RDWR | O_NOCTTY)
        guard masterFD >= 0 else {
            throw RefreshError.ptyAllocationFailed(errno)
        }
        guard Darwin.grantpt(masterFD) == 0,
              Darwin.unlockpt(masterFD) == 0,
              let slaveNamePtr = Darwin.ptsname(masterFD) else {
            let err = errno
            Darwin.close(masterFD)
            throw RefreshError.ptyAllocationFailed(err)
        }
        let slavePath = String(cString: slaveNamePtr)

        // 设置合理的终端窗口尺寸（80×24），确保 TUI 正常渲染底部 statusLine
        var winSize = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        _ = Darwin.ioctl(masterFD, TIOCSWINSZ, &winSize)

        // 设为非阻塞读取，禁止向对端已关闭的 PTY 写入时触发 SIGPIPE，并设置 CLOEXEC 避免泄漏到子进程
        let flags = Darwin.fcntl(masterFD, F_GETFL)
        if flags >= 0 {
            _ = Darwin.fcntl(masterFD, F_SETFL, flags | O_NONBLOCK)
        }
        _ = Darwin.fcntl(masterFD, F_SETNOSIGPIPE, 1)
        _ = Darwin.fcntl(masterFD, F_SETFD, FD_CLOEXEC)

        // 2. 准备环境变量与 posix_spawn 参数
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["AGY_QUOTA_DATA_DIR"] = paths.appSupportDir.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let currentPath = env["PATH"] ?? "/usr/bin:/bin"
        let missing = extraPaths.filter { !currentPath.split(separator: ":").contains(Substring($0)) }
        if !missing.isEmpty {
            env["PATH"] = (missing + [currentPath]).joined(separator: ":")
        }

        let cwdPath = resolveTrustedWorkingDirectory().path
        let store = QuotaStore(paths: paths)
        let startedAt = Date()
        let startMono = CFAbsoluteTimeGetCurrent()

        let pid: pid_t
        do {
            pid = try Self.spawnInControllingPTY(
                executablePath: executableURL.path,
                cwdPath: cwdPath,
                slavePath: slavePath,
                environment: env
            )
        } catch {
            Darwin.close(masterFD)
            throw error
        }

        var childExited = false
        var childExitCode: Int32 = 0

        defer {
            if !childExited {
                Self.shutdownChild(pid: pid, masterFD: masterFD)
            }
            Darwin.close(masterFD)
        }

        var buffer = [UInt8](repeating: 0, count: 4096)
        var capturedCandidate: (account: AccountQuotaState, firstSeenMono: Double)?

        while true {
            // 持续排空 PTY 输出缓冲，防止子进程阻塞在 stdout 写入
            while true {
                let n = Darwin.read(masterFD, &buffer, buffer.count)
                if n <= 0 { break }
            }

            // 非阻塞检查子进程是否已退出
            if !childExited {
                var status: Int32 = 0
                let w = Darwin.waitpid(pid, &status, WNOHANG)
                if w == pid {
                    childExited = true
                    childExitCode = Self.decodeExitStatus(status)
                }
            }

            let nowMono = CFAbsoluteTimeGetCurrent()
            let elapsed = nowMono - startMono

            let snapshot = store.loadOfficialQuota()
            if let fresh = snapshot.accounts.values
                .filter({ $0.capturedAt >= startedAt.addingTimeInterval(-0.05) && !$0.buckets.isEmpty })
                .sorted(by: { $0.capturedAt > $1.capturedAt })
                .first {
                if fresh.planTier != nil {
                    return RefreshResult(email: fresh.email, account: fresh, elapsedSeconds: elapsed)
                }
                if let prev = capturedCandidate {
                    if nowMono - prev.firstSeenMono >= 0.6 {
                        return RefreshResult(email: fresh.email, account: fresh, elapsedSeconds: elapsed)
                    }
                    capturedCandidate = (fresh, prev.firstSeenMono)
                } else {
                    capturedCandidate = (fresh, nowMono)
                }
            }

            if childExited {
                let finalSnap = store.loadOfficialQuota()
                if let fresh = finalSnap.accounts.values
                    .filter({ $0.capturedAt >= startedAt.addingTimeInterval(-0.05) && !$0.buckets.isEmpty })
                    .sorted(by: { $0.capturedAt > $1.capturedAt })
                    .first {
                    return RefreshResult(email: fresh.email, account: fresh, elapsedSeconds: elapsed)
                }
                if let candidate = capturedCandidate {
                    return RefreshResult(email: candidate.account.email, account: candidate.account, elapsedSeconds: elapsed)
                }
                throw RefreshError.processExitedEarly(childExitCode)
            }

            if elapsed >= timeoutSeconds {
                if let candidate = capturedCandidate {
                    return RefreshResult(email: candidate.account.email, account: candidate.account, elapsedSeconds: elapsed)
                }
                throw RefreshError.timedOut(timeoutSeconds)
            }

            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private static func spawnInControllingPTY(
        executablePath: String,
        cwdPath: String,
        slavePath: String,
        environment: [String: String]
    ) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            throw RefreshError.launchFailed("posix_spawn_file_actions_init 失败")
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        var attr: posix_spawnattr_t?
        guard posix_spawnattr_init(&attr) == 0 else {
            throw RefreshError.launchFailed("posix_spawnattr_init 失败")
        }
        defer { posix_spawnattr_destroy(&attr) }

        // 独立会话 + 继承后打开 slavePath（不带 O_NOCTTY）即可自动成为控制终端 /dev/tty
        let flags = Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT)
        posix_spawnattr_setflags(&attr, flags)

        posix_spawn_file_actions_addchdir_np(&actions, cwdPath)
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, slavePath, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, STDIN_FILENO, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, STDIN_FILENO, STDERR_FILENO)

        let argvStrings = [executablePath]
        let envStrings = environment.map { "\($0.key)=\($0.value)" }

        let cArgv = argvStrings.map { strdup($0) } + [nil]
        let cEnvp = envStrings.map { strdup($0) } + [nil]
        defer {
            for p in cArgv { if let p { free(p) } }
            for p in cEnvp { if let p { free(p) } }
        }

        var pid: pid_t = 0
        let rc = executablePath.withCString { cPath in
            posix_spawn(&pid, cPath, &actions, &attr, cArgv, cEnvp)
        }
        guard rc == 0 else {
            throw RefreshError.launchFailed("posix_spawn 返回 errno \(rc)")
        }
        return pid
    }

    private static func shutdownChild(pid: pid_t, masterFD: Int32) {
        guard pid > 0 else { return }

        // 先发送两次 Ctrl+D 尝试交互退出
        var eofBytes: [UInt8] = [0x04, 0x04]
        _ = Darwin.write(masterFD, &eofBytes, eofBytes.count)
        if waitForChildExit(pid: pid, timeout: 0.6) { return }

        // 仅当子进程确实处于独立进程组且不同于当前主进程组时，才向其进程组发信号，绝不误伤主进程
        let childPgid = Darwin.getpgid(pid)
        let ownPgid = Darwin.getpgrp()
        let canSignalGroup = (childPgid == pid && childPgid > 0 && childPgid != ownPgid)

        if canSignalGroup {
            Darwin.kill(-pid, SIGTERM)
        } else {
            Darwin.kill(pid, SIGTERM)
        }
        if waitForChildExit(pid: pid, timeout: 2.5) { return }

        if canSignalGroup {
            Darwin.kill(-pid, SIGKILL)
        } else {
            Darwin.kill(pid, SIGKILL)
        }
        _ = waitForChildExit(pid: pid, timeout: 0.5)
    }

    private static func waitForChildExit(pid: pid_t, timeout: TimeInterval) -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        var status: Int32 = 0
        while CFAbsoluteTimeGetCurrent() < deadline {
            let w = Darwin.waitpid(pid, &status, WNOHANG)
            if w == pid || w < 0 {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    private static func decodeExitStatus(_ status: Int32) -> Int32 {
        // POSIX WIFEXITED / WEXITSTATUS 等价解析
        if (status & 0x7f) == 0 {
            return (status >> 8) & 0xff
        }
        return 128 + (status & 0x7f)
    }
}

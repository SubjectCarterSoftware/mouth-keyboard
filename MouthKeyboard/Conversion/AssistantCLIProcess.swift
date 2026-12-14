import Darwin
import Foundation

// MARK: - Process running

struct AssistantCLIProcessResult: Equatable, Sendable {
    var stdout: String
    var stderr: String
    var exitCode: Int32
    var timedOut: Bool
}

/// Runs one shell command with text on standard input. A protocol so tests can
/// substitute a recording fake and never launch a process.
protocol AssistantCLIProcessRunning: Sendable {
    func run(
        command: String,
        stdin: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> AssistantCLIProcessResult
}

/// Runs `/bin/zsh -c <command>` in its own process group so a timeout can kill the
/// shell and everything it started.
final class AssistantCLIPosixRunner: AssistantCLIProcessRunning, @unchecked Sendable {
    func run(
        command: String,
        stdin: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> AssistantCLIProcessResult {
        let handle = ProcessHandle()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AssistantCLIProcessResult, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        continuation.resume(returning: try Self.runBlocking(
                            command: command,
                            loginShell: false,
                            stdin: stdin,
                            workingDirectory: workingDirectory,
                            environment: environment,
                            timeout: timeout,
                            handle: handle
                        ))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            handle.cancel()
        }
        if handle.isCancelled { throw RewriteError.cancelled }
        return result
    }

    /// Tracks the child's process group so it can be killed from another thread.
    final class ProcessHandle: @unchecked Sendable {
        private let lock = NSLock()
        private var pid: pid_t?
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        func attach(_ pid: pid_t) {
            lock.lock()
            self.pid = pid
            let shouldKill = cancelled
            lock.unlock()
            if shouldKill { killGroup() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
            killGroup()
        }

        func killGroup() {
            lock.lock()
            let target = pid
            lock.unlock()
            if let target { _ = kill(-target, SIGKILL) }
        }
    }

    private final class ByteBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var status: Int32 = 0

        func append(_ bytes: UnsafeBufferPointer<UInt8>) {
            lock.lock(); data.append(bytes); lock.unlock()
        }

        func snapshot() -> Data {
            lock.lock(); defer { lock.unlock() }
            return data
        }

        func setStatus(_ value: Int32) {
            lock.lock(); status = value; lock.unlock()
        }

        func currentStatus() -> Int32 {
            lock.lock(); defer { lock.unlock() }
            return status
        }
    }

    /// Blocking implementation. Also used directly (off the main thread) for the short
    /// probes that detect CLIs and capture the login-shell PATH.
    static func runBlocking(
        command: String,
        loginShell: Bool,
        stdin: String,
        workingDirectory: URL?,
        environment: [String: String],
        timeout: TimeInterval,
        handle: ProcessHandle = ProcessHandle()
    ) throws -> AssistantCLIProcessResult {
        var inPipe: [Int32] = [-1, -1]
        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]
        guard pipe(&inPipe) == 0, pipe(&outPipe) == 0, pipe(&errPipe) == 0 else {
            throw RewriteError.launchFailed("could not create pipes")
        }

        var fileActions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&fileActions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&fileActions)
            posix_spawnattr_destroy(&attributes)
        }

        posix_spawn_file_actions_adddup2(&fileActions, inPipe[0], 0)
        posix_spawn_file_actions_adddup2(&fileActions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&fileActions, errPipe[1], 2)
        if let workingDirectory {
            posix_spawn_file_actions_addchdir_np(&fileActions, workingDirectory.path)
        }
        // New process group (so the whole tree can be killed) and no inherited descriptors.
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let arguments = ["/bin/zsh", loginShell ? "-lc" : "-c", command]
        let environmentStrings = environment.map { "\($0.key)=\($0.value)" }
        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environmentStrings.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var pid: pid_t = 0
        let spawnStatus = posix_spawn(&pid, "/bin/zsh", &fileActions, &attributes, argv, envp)
        close(inPipe[0])
        close(outPipe[1])
        close(errPipe[1])
        guard spawnStatus == 0 else {
            close(inPipe[1])
            close(outPipe[0])
            close(errPipe[0])
            throw RewriteError.launchFailed(String(cString: strerror(spawnStatus)))
        }
        handle.attach(pid)
        _ = fcntl(inPipe[1], F_SETNOSIGPIPE, 1)

        let stdoutBox = ByteBox()
        let stderrBox = ByteBox()
        let readers = DispatchGroup()
        for (fd, box) in [(outPipe[0], stdoutBox), (errPipe[0], stderrBox)] {
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    let count = read(fd, &buffer, buffer.count)
                    if count > 0 {
                        buffer.withUnsafeBufferPointer { box.append(UnsafeBufferPointer(rebasing: $0[0..<count])) }
                    } else if count < 0 && errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
                close(fd)
                readers.leave()
            }
        }

        let input = Array(stdin.utf8)
        let writeFD = inPipe[1]
        DispatchQueue.global(qos: .userInitiated).async {
            var offset = 0
            while offset < input.count {
                let written = input.withUnsafeBytes { raw in
                    write(writeFD, raw.baseAddress!.advanced(by: offset), input.count - offset)
                }
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            close(writeFD)
        }

        let exited = DispatchSemaphore(value: 0)
        let statusBox = ByteBox()
        DispatchQueue.global(qos: .userInitiated).async {
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            statusBox.setStatus(status)
            exited.signal()
        }

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            handle.killGroup()
            exited.wait()
        }
        if readers.wait(timeout: .now() + 2) == .timedOut {
            // Something the command started still holds the pipes open.
            handle.killGroup()
            _ = readers.wait(timeout: .now() + 1)
        }

        let status = statusBox.currentStatus()
        let signalNumber = status & 0x7f
        let exitCode: Int32 = signalNumber == 0 ? (status >> 8) & 0xff : 128 + signalNumber
        return AssistantCLIProcessResult(
            stdout: String(decoding: stdoutBox.snapshot(), as: UTF8.self),
            stderr: String(decoding: stderrBox.snapshot(), as: UTF8.self),
            exitCode: exitCode,
            timedOut: timedOut
        )
    }
}

// MARK: - Locating the CLIs and the shell environment

/// Finds installed CLIs: common install directories first, then the login shell.
struct AssistantCLILocator: Sendable {
    var home: String
    var isExecutable: @Sendable (String) -> Bool
    /// Resolves a command name with the user's login shell (`command -v`).
    var shellLookup: @Sendable (String) -> String?

    static let live = AssistantCLILocator(
        home: NSHomeDirectory(),
        isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
        shellLookup: { name in
            guard let result = try? AssistantCLIPosixRunner.runBlocking(
                command: "command -v \(AssistantCLICommandBuilder.quote(name))",
                loginShell: true,
                stdin: "",
                workingDirectory: nil,
                environment: ProcessInfo.processInfo.environment,
                timeout: 5
            ), result.exitCode == 0 else { return nil }
            return result.stdout
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .last(where: { $0.hasPrefix("/") })
        }
    )

    /// Directory check only — cheap enough to call while building preferences.
    func quickPath(for cli: AssistantCLI) -> String? {
        for directory in cli.commonDirectories(home: home) {
            let candidate = directory + "/" + cli.executableName
            if isExecutable(candidate) { return candidate }
        }
        return nil
    }

    /// Directory check, then the login shell. May block for a moment; call off the main thread.
    func path(for cli: AssistantCLI) -> String? {
        if let quick = quickPath(for: cli) { return quick }
        if let found = shellLookup(cli.executableName), isExecutable(found) { return found }
        return nil
    }
}

enum AssistantCLIEnvironment {
    private static let lock = NSLock()
    private static var cachedPath: String??

    /// The PATH a login shell would have. Apps launched from the Dock don't get it.
    /// Captured once and reused.
    static func loginShellPath() -> String? {
        lock.lock()
        if let cachedPath {
            lock.unlock()
            return cachedPath
        }
        lock.unlock()

        let captured = (try? AssistantCLIPosixRunner.runBlocking(
            command: "printf %s \"$PATH\"",
            loginShell: true,
            stdin: "",
            workingDirectory: nil,
            environment: ProcessInfo.processInfo.environment,
            timeout: 5
        ))
        let value: String? = {
            guard let captured, captured.exitCode == 0 else { return nil }
            let line = captured.stdout
                .split(whereSeparator: \.isNewline)
                .last(where: { $0.contains(":") || $0.hasPrefix("/") })
            return line.map(String.init)
        }()

        lock.lock()
        cachedPath = .some(value)
        lock.unlock()
        return value
    }

    /// Process environment with PATH widened by the login-shell PATH and the common CLI directories.
    static func environment(
        loginPath: String?,
        base: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory()
    ) -> [String: String] {
        var environment = base
        var entries: [String] = []
        func add(_ path: String) {
            path.split(separator: ":").map(String.init).forEach { entry in
                if !entry.isEmpty, !entries.contains(entry) { entries.append(entry) }
            }
        }
        add(loginPath ?? "")
        add(base["PATH"] ?? "")
        AssistantCLI.allCases.forEach { cli in
            cli.commonDirectories(home: home).forEach(add)
        }
        add("/usr/bin:/bin:/usr/sbin:/sbin")
        environment["PATH"] = entries.joined(separator: ":")
        return environment
    }
}

/// The empty, app-owned folder CLIs run in, so a CLI with file access has nothing of the user's to see.
enum AssistantCLIWorkspace {
    static func ensureDirectory(fileManager: FileManager = .default) throws -> URL {
        let appSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = appSupport
            .appendingPathComponent("MouthKeyboard", isDirectory: true)
            .appendingPathComponent("AssistantWorkspace", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

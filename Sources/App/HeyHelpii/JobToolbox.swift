import HelpiiModel
import Darwin
import Foundation
import AppCore

/// The job lanes' own tools: files, commands, pages. No package holds these (HelpiiModel: "no real tools"). Every path
/// goes through `WorkspaceConfinement`; every command through `ApprovalCenter`.
struct JobToolbox: Sendable {
    let workspace: URL
    let confinement: WorkspaceConfinement
    /// `read` and `view_image` only: the workspace, plus the skill files a turn's prompt points at. Writes stay in
    /// `confinement`.
    let readConfinement: WorkspaceConfinement
    let threadKey: String
    let turnID: String
    let approvals: @Sendable (ApprovalRequest) async -> ApprovalDecision
    /// Where a cut command output is kept whole (`<support>/CommandOutput`); jobs may read it.
    var commandOutputFolder: URL?
    var fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    static let handled: Set<String> = [
        JobTools.read.name, JobTools.write.name, JobTools.edit.name, JobTools.runCommand.name, JobTools.viewImage.name, JobTools.fetchURL.name,
    ]

    private static let imageTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]

    func run(_ call: StreamedToolCall) async -> ToolRunResult {
        do {
            switch call.name {
            case JobTools.read.name: return try read(call.input)
            case JobTools.write.name: return try write(call.input)
            case JobTools.edit.name: return try edit(call.input)
            case JobTools.viewImage.name: return try viewImage(call.input)
            case JobTools.runCommand.name: return try await runCommand(call.input)
            case JobTools.fetchURL.name: return try await fetchURL(call.input)
            default: return Self.failure("\(call.name) isn't available.")
            }
        } catch is CancellationError {
            return ToolRunResult(content: ToolResults.cancelled, isError: true)
        } catch {
            return Self.failure(error.localizedDescription)
        }
    }

    static func failure(_ message: String) -> ToolRunResult {
        ToolRunResult(content: ToolResults.status("error", message: message), isError: true)
    }

    /// Relative paths are the workspace's. `WorkspaceConfinement` takes absolute ones.
    private func resolve(_ path: String) throws -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let absolute = expanded.hasPrefix("/") ? expanded : workspace.appendingPathComponent(expanded).path
        return try confinement.resolve(absolute)
    }

    private func resolveForReading(_ path: String) throws -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return try readConfinement.resolve(expanded.hasPrefix("/") ? expanded : workspace.appendingPathComponent(expanded).path)
    }

    private func read(_ input: JSONValue) throws -> ToolRunResult {
        guard let path = input["path"]?.stringValue else { return Self.failure("read needs a path.") }
        let url = try resolveForReading(path)
        if let image = try imageResult(url) { return image }
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        var lines = text.components(separatedBy: "\n")
        let total = lines.count
        let first = max(1, input["offset"]?.intValue ?? 1)
        lines = Array(lines.dropFirst(first - 1))
        lines = Array(lines.prefix(min(input["limit"]?.intValue ?? JobTools.outputLineLimit, JobTools.outputLineLimit)))
        var body = lines.joined(separator: "\n")
        var cut = first - 1 + lines.count < total
        if body.utf8.count > JobTools.outputByteLimit {
            body = String(decoding: body.utf8.prefix(JobTools.outputByteLimit), as: UTF8.self)
            cut = true
        }
        return ToolRunResult(content: .string(cut ? body + "\n[Cut. \(total) lines in all. Use offset and limit for the rest.]" : body))
    }

    private func imageResult(_ url: URL) throws -> ToolRunResult? {
        guard let type = Self.imageTypes[url.pathExtension.lowercased()] else { return nil }
        let data = try Data(contentsOf: url)
        return ToolRunResult(content: ToolResults.status("shown"), attachments: [ContentBlock.image(base64: data.base64EncodedString(), mediaType: type)])
    }

    private func viewImage(_ input: JSONValue) throws -> ToolRunResult {
        guard let path = input["path"]?.stringValue else { return Self.failure("view_image needs a path.") }
        guard let image = try imageResult(try resolveForReading(path)) else { return Self.failure("That isn't an image I can show.") }
        return image
    }

    private func write(_ input: JSONValue) throws -> ToolRunResult {
        guard let path = input["path"]?.stringValue, let content = input["content"]?.stringValue else { return Self.failure("write needs a path and content.") }
        let url = try resolve(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url, options: .atomic)
        return ToolRunResult(content: ToolResults.status("written", extra: ["bytes": .number(Double(content.utf8.count))]))
    }

    private func edit(_ input: JSONValue) throws -> ToolRunResult {
        guard let path = input["path"]?.stringValue, let edits = TextEdits.parse(input) else { return Self.failure("edit needs a path and edits.") }
        let url = try resolve(path)
        let original = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        try Data(try TextEdits.apply(edits, to: original).utf8).write(to: url, options: .atomic)
        return ToolRunResult(content: ToolResults.status("edited"))
    }

    private func runCommand(_ input: JSONValue) async throws -> ToolRunResult {
        guard let command = input["command"]?.stringValue, !command.isEmpty else { return Self.failure("bash needs a command.") }
        let timeout = BashOutput.timeoutSeconds(input["timeout"]?.doubleValue)
        let environment = BashOutput.environment(
            base: ProcessInfo.processInfo.environment, workspace: workspace, home: NSHomeDirectory(), timeZone: TimeZone.current.identifier,
            extra: [:])
        let run = try await ShellCommand.run(command, workingDirectory: workspace, timeout: timeout, environment: environment)
        let path = BashOutput.needsFile(run.output) ? commandOutputFolder.flatMap { Self.keepFullOutput(run.output, in: $0) } : nil
        let result = BashOutput.result(output: run.output, ending: run.ending, fullOutputPath: path)
        return ToolRunResult(content: .string(result.text), isError: result.isError)
    }

    /// `pi-bash-<16 hex>.log` in `folder`; files there older than a day are removed first.
    static func keepFullOutput(_ output: String, in folder: URL, now: Date = Date()) -> String? {
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if let old = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for file in old where file.lastPathComponent.hasPrefix(BashOutput.tempFilePrefix) {
                let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                if now.timeIntervalSince(changed) > 86_400 { try? manager.removeItem(at: file) }
            }
        }
        var bytes = [UInt8](repeating: 0, count: 8)
        arc4random_buf(&bytes, bytes.count)
        let file = folder.appendingPathComponent("\(BashOutput.tempFilePrefix)-\(bytes.map { String(format: "%02x", $0) }.joined()).log")
        guard (try? Data(output.utf8).write(to: file)) != nil else { return nil }
        return file.path
    }

    /// A loopback or private address is another program on this machine or network, an external action, so it asks.
    /// Literal addresses and `localhost` names only: no DNS lookup. Only http and https.
    private func fetchURL(_ input: JSONValue) async throws -> ToolRunResult {
        guard let text = input["url"]?.stringValue, let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return Self.failure("fetch_url needs an http or https address.")
        }
        if Self.isLocalHost(url.host) {
            let decision = await approvals(ApprovalRequest(kind: .externalTool, title: "Read a local address", detail: workspace.path, payload: text, threadKey: threadKey, turnID: turnID))
            guard decision != .decline else { return ToolRunResult(content: ToolResults.status("declined", message: "They declined, so it was not read.")) }
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await fetch(request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return Self.failure("The page answered \(http.statusCode).") }
        let page = Self.plainText(String(decoding: data, as: UTF8.self))
        let offset = max(0, input["offset"]?.intValue ?? 0)
        let count = min(input["max_chars"]?.intValue ?? JobTools.fetchDefaultCharacters, JobTools.fetchMaximumCharacters)
        let piece = String(page.dropFirst(offset).prefix(count))
        return ToolRunResult(content: .string(offset + piece.count < page.count ? piece + "\n[Cut. \(page.count) characters in all.]" : piece))
    }

    static func isLocalHost(_ host: String?) -> Bool {
        guard let name = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !name.isEmpty else { return true }
        if name.contains(":") { return name == "::" || name == "::1" || name.hasPrefix("fe80:") || name.hasPrefix("fc") || name.hasPrefix("fd") }
        if name == "localhost" || name.hasSuffix(".localhost") || name.hasSuffix(".local") { return true }
        let parts = name.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 127 || parts[0] == 10 || parts[0] == 0 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 169 && parts[1] == 254)
    }

    /// Tags out, script and style with their contents out, blank runs folded. Approximate: no page structure survives.
    static func plainText(_ html: String) -> String {
        var text = html
        for (pattern, replacement) in [("(?is)<(script|style)[^>]*>.*?</\\1>", " "), ("(?s)<[^>]+>", " "), ("[ \\t\\r\\f]+", " "), ("\\n\\s*\\n+", "\n")] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (entity, plain) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: entity, with: plain)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A command in its own process group, so cancelling stops everything it started. Carried over from the old `WorkspaceTools`, which
/// this behavior was tested on; the test moved with it (`ShellCommandTests`).
final class ShellCommand: @unchecked Sendable {
    struct Failed: LocalizedError {
        let errorDescription: String?
    }

    private let lock = NSLock()
    private var pid: pid_t = 0
    private var cancelled = false

    struct Run: Sendable {
        var output: String
        var ending: BashOutput.Ending
    }

    /// The environment is the whole of it (`BashOutput.environment`); with none given, this process's.
    static func run(_ command: String, workingDirectory: URL, timeout: TimeInterval, environment: [String: String]? = nil) async throws -> Run {
        let runner = ShellCommand()
        return try await withTaskCancellationHandler(
            operation: {
                try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        do {
                            continuation.resume(returning: try runner.execute(command, workingDirectory: workingDirectory, timeout: timeout, environment: environment))
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            },
            onCancel: { runner.cancel() })
    }

    private func cancel() {
        lock.lock()
        cancelled = true
        let owned = pid
        lock.unlock()
        guard owned > 0 else { return }
        kill(-owned, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [weak self] in self?.forceKill(owned) }
    }

    private func forceKill(_ owned: pid_t) {
        lock.lock()
        let active = pid == owned
        lock.unlock()
        if active { kill(-owned, SIGKILL) }
    }

    private func execute(_ command: String, workingDirectory: URL, timeout: TimeInterval, environment given: [String: String]?) throws -> Run {
        let manager = FileManager.default
        try manager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let output = manager.temporaryDirectory.appendingPathComponent("heyhelpii-command-\(UUID().uuidString).log")
        manager.createFile(atPath: output.path, contents: nil)
        defer { try? manager.removeItem(at: output) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, output.path, O_WRONLY | O_TRUNC, 0o600)
        posix_spawn_file_actions_adddup2(&actions, STDOUT_FILENO, STDERR_FILENO)
        posix_spawn_file_actions_addchdir_np(&actions, workingDirectory.path)
        // `bash -s` reads the command from its input (`$u`: `commandTransport: "stdin"`).
        var input: [Int32] = [0, 0]
        guard pipe(&input) == 0 else { throw Failed(errorDescription: "Could not start the command.") }
        posix_spawn_file_actions_adddup2(&actions, input[0], STDIN_FILENO)
        posix_spawn_file_actions_addclose(&actions, input[1])
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A command starts with no signal blocked and every signal at its default: a GCD thread blocks signals, and bash (unlike zsh) keeps
        // the mask it was given, so a stop's SIGTERM would not reach its children.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var allSignals = sigset_t()
        sigfillset(&allSignals)
        posix_spawnattr_setsigdefault(&attributes, &allSignals)

        let shell: [String] = ["/bin/bash", "-s"]
        let arguments = shell.map { strdup($0) }
        defer { arguments.forEach { free($0) } }
        let environment = (given ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") }
        defer { environment.forEach { free($0) } }
        var spawned: pid_t = 0
        let code = (arguments + [nil]).withUnsafeBufferPointer { argv in
            (environment + [nil]).withUnsafeBufferPointer { envp in
                posix_spawn(&spawned, "/bin/bash", &actions, &attributes, UnsafeMutablePointer(mutating: argv.baseAddress!), UnsafeMutablePointer(mutating: envp.baseAddress!))
            }
        }
        close(input[0])
        guard code == 0 else {
            close(input[1])
            throw Failed(errorDescription: "Could not start the command: \(String(cString: strerror(code)))")
        }
        let writer = input[1]
        let script = Data((command.hasSuffix("\n") ? command : command + "\n").utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            script.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let wrote = Darwin.write(writer, raw.baseAddress! + offset, raw.count - offset)
                    if wrote <= 0 { break }
                    offset += wrote
                }
            }
            close(writer)
        }

        lock.lock()
        pid = spawned
        let cancelledEarly = cancelled
        lock.unlock()
        if cancelledEarly { cancel() }

        let start = Date()
        var status: Int32 = 0
        var timedOut = false
        while waitpid(spawned, &status, WNOHANG) == 0 {
            if Date().timeIntervalSince(start) > timeout {
                timedOut = true
                kill(-spawned, SIGTERM)
                usleep(100_000)
                kill(-spawned, SIGKILL)
                _ = waitpid(spawned, &status, 0)
                break
            }
            usleep(20_000)
        }
        // Children still in this command's group cannot outlive it.
        kill(-spawned, SIGTERM)
        kill(-spawned, SIGKILL)

        lock.lock()
        pid = 0
        let stopped = cancelled
        lock.unlock()
        if stopped { throw CancellationError() }
        let text = String(decoding: try Data(contentsOf: output), as: UTF8.self)
        if timedOut { return Run(output: text, ending: .timedOut(seconds: timeout)) }
        // A signal ends as 128 plus its number, as the library reports it.
        let signal = status & 0x7f
        let exitCode = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        return Run(output: text, ending: .exited(exitCode))
    }
}

import Foundation
@testable import DockerClient

/// Answers commands in turn, then with `answer`, and records each command it was asked to run.
final class StubRunner: CommandRunner, @unchecked Sendable {
    struct Call: Equatable {
        var executable = "/usr/local/bin/docker"
        var arguments: [String]
        var input = Data()
        var timeout: TimeInterval = 30
        var directory: URL?
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    var answer: @Sendable () throws -> CommandResult = { CommandResult(exitCode: 0) }
    /// Answers in turn, one per command, before `answer` answers the rest.
    var answers: [CommandResult] = []

    var calls: [Call] { lock.withLock { recorded } }
    /// A client of this stub, as if docker were /usr/local/bin/docker.
    var client: DockerCommandLine { client(settings: .defaults) }

    func client(settings: Docker.Settings) -> DockerCommandLine {
        DockerCommandLine(runner: self, locateDocker: { "/usr/local/bin/docker" }, settings: settings)
    }

    func run(
        _ executable: String, _ arguments: [String], input: Data, timeout: TimeInterval, at directory: URL?
    ) async throws -> CommandResult {
        let queued = lock.withLock {
            recorded.append(Call(executable: executable, arguments: arguments, input: input, timeout: timeout, directory: directory))
            return answers.isEmpty ? nil : answers.removeFirst()
        }
        return try queued ?? answer()
    }
}

extension CommandRunner {
    /// Without input, in the app's own folder.
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> CommandResult {
        try await run(executable, arguments, input: Data(), timeout: timeout, at: nil)
    }
}

extension CommandResult {
    /// What a command that went well printed.
    static func printed(_ text: String) -> CommandResult { CommandResult(exitCode: 0, stdout: Data(text.utf8)) }

    /// What a command that failed wrote to standard error.
    static func failed(_ errors: String, exitCode: Int32 = 1) -> CommandResult {
        CommandResult(exitCode: exitCode, stderr: Data(errors.utf8))
    }
}

extension Date {
    /// A time since 1970, with its fraction apart: together, they have more digits than fit into one number.
    init(seconds: TimeInterval, plus fraction: TimeInterval = 0) {
        self = Date(timeIntervalSince1970: seconds).addingTimeInterval(fraction)
    }
}

/// A folder that is deleted with this object.
final class TemporaryFolder: Sendable {
    let url: URL

    init(in parent: URL = URL(filePath: NSTemporaryDirectory())) throws {
        url = parent.appending(path: "docker-wrapper-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ name: String, _ text: String) throws -> URL {
        let file = url.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    /// Writes a script that can be run, such as a docker that isn't docker.
    @discardableResult
    func writeProgram(_ name: String, _ text: String) throws -> URL {
        let program = try write(name, text)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path(percentEncoded: false))
        return program
    }
}

import Foundation

/// Runs the docker on this Mac.
struct DockerCommandLine: Docker.Client {
    /// docker prints no hints ("What's next") beside its answers.
    static let environment = ["DOCKER_CLI_HINTS": "false", "DOCKER_CLI_HOOKS": "false"]

    /// The docker on this Mac, or the one that the settings name.
    static func live(settings: Docker.Settings) -> DockerCommandLine {
        let path = (settings.environment ?? ProcessInfo.processInfo.environment)["PATH"]
        var environment = environment
        environment["PATH"] = DockerLocator.searchPath(path, chosen: settings.executable)
        let runner = ProcessRunner(environment: settings.environment, adding: environment, usesTerminal: settings.usesTerminal)
        return DockerCommandLine(
            runner: runner, locateDocker: { DockerLocator.find(chosen: settings.executable) }, settings: settings
        )
    }

    let runner: any CommandRunner
    private let locateDocker: @Sendable () -> String?
    /// Which engine docker talks to, and how long each command may take.
    let settings: Docker.Settings

    init(
        runner: any CommandRunner, locateDocker: @escaping @Sendable () -> String?, settings: Docker.Settings = .defaults
    ) {
        self.runner = runner
        self.locateDocker = locateDocker
        self.settings = settings
    }

    var isInstalled: Bool { locateDocker() != nil }

    func engine() async throws(Docker.Error) -> Docker.Engine {
        // Not `docker info`: it takes longer, and before Docker 28 it doesn't fail without an engine.
        try await Docker.Engine(Self.decode(EngineAnswer.self, from: run(["version", "--format", "{{json .Server}}"])))
    }

    // MARK: Containers

    func containers(includingStopped: Bool) async throws(Docker.Error) -> [Docker.Container] {
        // Only the IDs come from `ls`: its other columns are for people. There, the label "a" with the value "1,b=2" looks
        // the same as two labels.
        let all = includingStopped ? ["--all"] : []
        let ids = try await lines(["container", "ls", "--quiet", "--no-trunc"] + all)
        return try await Self.decode([ContainerAnswer].self, from: inspect("container", ids)).map { Docker.Container($0) }
    }

    func container(_ container: String) async throws(Docker.Error) -> Docker.Container {
        let answers = try await Self.decode([ContainerAnswer].self, from: run(["container", "inspect", "--", container]))
        guard let answer = answers.first else { throw .notFound("No such container: \(container)") }
        return Docker.Container(answer)
    }

    @discardableResult
    func launch(_ container: Docker.NewContainer) async throws(Docker.Error) -> String {
        // In two steps, and not with `docker run`: it leaves a container that it couldn't start.
        guard let id = try await lines(["container", "create"] + container.arguments, timeout: settings.longTimeout).last else {
            throw .failed("docker gave no ID for the container")
        }
        do {
            _ = try await run(["container", "start", "--", id], timeout: settings.longTimeout)
        } catch {
            // In a task of its own, because this one can be cancelled. The volumes without a name are the container's own.
            await Task { _ = try? await run(["container", "rm", "--force", "--volumes", "--", id]) }.value
            throw error
        }
        return id
    }

    func start(_ container: String) async throws(Docker.Error) {
        _ = try await run(["container", "start", "--", container])
    }

    func stop(_ container: String) async throws(Docker.Error) {
        _ = try await run(["container", "stop", "--", container], timeout: settings.longTimeout)
    }

    func restart(_ container: String) async throws(Docker.Error) {
        _ = try await run(["container", "restart", "--", container], timeout: settings.longTimeout)
    }

    func remove(_ container: String, force: Bool) async throws(Docker.Error) {
        _ = try await run(["container", "rm"] + (force ? ["--force"] : []) + ["--", container])
    }

    func execute(
        _ command: [String], in container: String, input: Data, timeout: TimeInterval?
    ) async throws(Docker.Error) -> Docker.Execution {
        guard !command.isEmpty else { throw .failed("There is no command to run") }
        let interactive = input.isEmpty ? [] : ["--interactive"]
        let result = try await attempt(
            ["container", "exec"] + interactive + ["--", container] + command, input: input, timeout: timeout
        )
        if let error = Self.errorBeforeExecution(of: result) { throw error }
        return Docker.Execution(exitCode: Int(result.exitCode), output: result.stdout, errors: result.errors)
    }

    func logs(of container: String, limit: Int) async throws(Docker.Error) -> [Docker.LogLine] {
        // For docker, a negative number is every line.
        let tail = limit == .max ? "all" : "\(max(limit, 0))"
        let result = try await attempt(["container", "logs", "--timestamps", "--tail=\(tail)", "--", container])
        guard result.exitCode == 0 else { throw Self.error(for: result) }
        return Docker.LogLine.list(output: result.stdout, errors: result.stderr)
    }

    // MARK: Images

    func images() async throws(Docker.Error) -> [Docker.Image] {
        // Docker 29 leaves out the images without a name by itself. Before it, docker lists them, unless it is told.
        let ids = try await lines(["image", "ls", "--quiet", "--no-trunc", "--filter=dangling=false"])
        // An image with two names is listed twice.
        var seen: Set<String> = []
        let answers = try await Self.decode([ImageAnswer].self, from: inspect("image", ids.filter { seen.insert($0).inserted }))
        return answers.map { Docker.Image($0) }.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }

    func image(_ image: String) async throws(Docker.Error) -> Docker.Image {
        let answers = try await Self.decode([ImageAnswer].self, from: run(["image", "inspect", "--", image]))
        guard let answer = answers.first else { throw .notFound("No such image: \(image)") }
        return Docker.Image(answer)
    }

    func pull(_ image: String) async throws(Docker.Error) {
        _ = try await run(["image", "pull", "--quiet", "--", image], timeout: settings.longTimeout)
    }

    func push(_ image: String) async throws(Docker.Error) {
        _ = try await run(["image", "push", "--quiet", "--", image], timeout: settings.longTimeout)
    }

    @discardableResult
    func build(at folder: URL, tag: String?, options: [String]) async throws(Docker.Error) -> String {
        // docker writes the ID in this file. With `--quiet` it would print it, but leave out why a step failed.
        let file = FileManager.default.temporaryDirectory.appending(path: "docker-wrapper-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let name = tag.map { ["--tag=\($0)"] } ?? []
        let arguments = ["image", "build", "--iidfile=\(file.path(percentEncoded: false))"] + name + options + ["--", "."]
        let result = try await attempt(arguments, timeout: settings.longTimeout, at: folder)
        guard result.exitCode == 0 else {
            // Without buildx, docker has an older builder. It writes the output of the steps to standard output.
            throw Self.error(for: CommandResult(exitCode: result.exitCode, stderr: result.stdout + result.stderr))
        }
        guard let id = try? String(contentsOf: file, encoding: .utf8) else { throw .failed("docker gave no ID for the image") }
        return id
    }

    func tag(_ image: String, as name: String) async throws(Docker.Error) {
        _ = try await run(["image", "tag", "--", image, name])
    }

    func removeImage(_ image: String, force: Bool) async throws(Docker.Error) {
        _ = try await run(["image", "rm"] + (force ? ["--force"] : []) + ["--", image])
    }

    // MARK: Running docker

    func run(
        _ arguments: [String], input: Data, timeout: TimeInterval?, at directory: URL?
    ) async throws(Docker.Error) -> Data {
        let result = try await attempt(arguments, input: input, timeout: timeout, at: directory)
        guard result.exitCode == 0 else { throw Self.error(for: result) }
        if input.isEmpty, Self.endsWithAQuestion(result.stdout) { throw .needsTerminal }
        return result.stdout
    }

    /// Runs `docker <arguments>`, whatever its exit code. Without a `timeout`, it uses the settings' `timeout`.
    private func attempt(
        _ arguments: [String], input: Data = Data(), timeout: TimeInterval? = nil, at directory: URL? = nil
    ) async throws(Docker.Error) -> CommandResult {
        guard let docker = locateDocker() else { throw .dockerMissing }
        let context = settings.context.map { ["--context=\($0)"] } ?? []
        do {
            return try await runner.run(
                docker, context + arguments, input: input, timeout: timeout ?? settings.timeout, at: directory
            )
        } catch CommandError.timedOut {
            throw .timedOut
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .failed(error.localizedDescription, underlying: error)
        }
    }

    /// The lines that a command printed, such as IDs.
    private func lines(_ arguments: [String], timeout: TimeInterval? = nil) async throws(Docker.Error) -> [String] {
        let output = try await run(arguments, input: Data(), timeout: timeout, at: nil)
        return String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    /// All about these containers or images, as JSON. One that was removed since it was listed is left out.
    private func inspect(_ kind: String, _ ids: [String]) async throws(Docker.Error) -> Data {
        // Without an ID, `inspect` is an error.
        guard !ids.isEmpty else { return Data("[]".utf8) }
        let result = try await attempt([kind, "inspect", "--"] + ids)
        let errors = result.errors.split(whereSeparator: \.isNewline)
        // docker prints what it found, fails, and has a line for each one that is gone.
        guard result.exitCode == 0 || !errors.isEmpty && errors.allSatisfy({ $0.contains("No such \(kind)") }) else {
            throw Self.error(for: result)
        }
        return result.stdout
    }

    private static func decode<Answer: Decodable>(_ type: Answer.Type, from json: Data) throws(Docker.Error) -> Answer {
        do {
            return try JSONDecoder().decode(type, from: json)
        } catch {
            throw .failed("docker's answer can't be read", underlying: error)
        }
    }
}

// MARK: Failures

extension DockerCommandLine {
    /// What a failed docker command means, from its words. docker speaks English only. Where there are several phrases for
    /// one thing, they are from different versions of it, from 24 to 29.
    static func error(for result: CommandResult) -> Docker.Error {
        let words = words(in: result.errors) ?? "docker exited with code \(result.exitCode)"
        let failed = Docker.Error.failed(words, underlying: Docker.CommandFailure(exitCode: Int(result.exitCode), errors: result.errors))
        // Only the line about the failure counts. The others can be any text, such as the output of a build.
        func says(_ phrases: String...) -> Bool { phrases.contains { words.contains($0) } }

        // This line has the command of the step, which can be any text too.
        if isAboutAStep(words) { return failed }
        // The last one is what Docker Desktop answers while its engine starts.
        if says(
            "Cannot connect to the Docker daemon", "failed to connect to the docker API",
            "check if the server supports the requested API version"
        ) { return .engineNotRunning }
        // Before "not found": a registry says both of an image that it doesn't want to talk about.
        if says(
            "repository does not exist or may require", "requested access to the resource is denied", "no basic auth credentials",
            "unauthorized: ", "401 Unauthorized"
        ) { return .authenticationFailed }
        if says("is already in use by container") { return .nameTaken }
        if says("port is already allocated", "address already in use") { return .portTaken }
        if says(
            "before removing or force remove", "before attempting removal or force remove", "must be unpaused first",
            "conflict: unable to", "volume is in use", "has active endpoints"
        ) { return .inUse(words) }
        if says(
            "No such container", "No such image", "No such object", "no such object", "no such volume", "manifest unknown",
            "tag does not exist", "does not exist locally"
        ) { return .notFound(words) }
        // "network x not found", with or without a period, and what Docker 29 says of an image that the registry doesn't
        // have.
        let isNotFound = words.trimmingCharacters(in: .punctuationCharacters).hasSuffix("not found")
        if isNotFound, says("network ", "failed to resolve reference") { return .notFound(words) }
        if says(" is not running") { return .containerNotRunning }
        if says("not a TTY", "stdin is not a terminal", "interactive login from a non") { return .needsTerminal }
        return failed
    }

    /// Whether a line says that a step of a build failed. The second phrase is from the older builder.
    private static func isAboutAStep(_ line: String) -> Bool {
        line.contains("did not complete successfully: exit code") || line.contains("returned a non-zero code")
    }

    /// Whether docker asked something and got no answer. `docker container prune` does nothing then, and says that all went
    /// well. Docker 24 also says how much it did.
    private static func endsWithAQuestion(_ output: Data) -> Bool {
        ["[y/N] ", "[y/N] Total reclaimed space: 0B\n"].contains { output.suffix($0.utf8.count) == Data($0.utf8) }
    }

    /// Why docker couldn't run a command in a container, or nil when the command ran. docker gives the command's exit code
    /// as its own, so only its words tell a command that failed from one that never ran.
    static func errorBeforeExecution(of result: CommandResult) -> Docker.Error? {
        // There is no such program in the container (127), or it can't be started (126). This goes to standard output.
        if [126, 127].contains(result.exitCode), result.stdout.starts(with: Data("OCI runtime exec failed: ".utf8)) {
            return error(for: CommandResult(exitCode: result.exitCode, stderr: result.stdout))
        }
        let starts = [
            "Error response from daemon: ", "Cannot connect to the Docker daemon", "failed to connect to the docker API",
            "error during connect: ",
        ]
        let isDockers = result.exitCode == 1 && result.stdout.isEmpty && starts.contains { result.errors.hasPrefix($0) }
        return isDockers ? error(for: result) : nil
    }

    /// The line that says what went wrong, without what docker puts before it.
    private static func words(in errors: String) -> String? {
        let lines = errors.replacing(/\u{1B}\[[0-9;]*m/, with: "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            // What docker adds for a person at a terminal.
            .filter { line in !line.isEmpty && !["Run 'docker", "See 'docker", "Usage:"].contains { line.hasPrefix($0) } }
        // docker marks its errors. Without a mark, what counts is at the end, after warnings and progress. A step of a build
        // comes first: its output can have such marks too.
        let marks = ["docker: ", "Error response from daemon: ", "ERROR: ", "Error: ", "error: "]
        let marked = lines.first { line in marks.contains { line.hasPrefix($0) } }
        guard var words = lines.last(where: isAboutAStep) ?? marked ?? lines.last else { return nil }
        while let mark = marks.first(where: words.hasPrefix) { words.removeFirst(mark.count) }
        return words
    }
}

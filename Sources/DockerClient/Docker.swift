import Foundation

/// Docker, through the `docker` command of this Mac. It works with any engine that the command reaches: Docker Desktop,
/// OrbStack, Colima, or one on another computer.
public enum Docker {
    /// A client that runs the docker installed on this Mac, or the one that the settings name. They also say which
    /// context it uses, how long each command may take, and which environment it gets (see `Settings`).
    public static func client(settings: Settings = .defaults) -> any Docker.Client {
        DockerCommandLine.live(settings: settings)
    }
}

extension Docker {
    // Inside `extension Docker`, `Error` is `Docker.Error`.
    /// What can be done with containers and images. Both are given by their name or by their ID.
    public protocol Client: Sendable {
        /// Whether docker is on this Mac. Looks at the disk only: the engine can still be off, which `engine` tells.
        var isInstalled: Bool { get }
        /// The engine that docker talks to. Throws `engineNotRunning` when none answers.
        func engine() async throws(Error) -> Engine

        /// The containers, the newest first: the ones that run or are paused and, with `includingStopped`, all of them.
        func containers(includingStopped: Bool) async throws(Error) -> [Container]
        /// Throws `notFound` when there is no such container.
        func container(_ container: String) async throws(Error) -> Container
        /// Makes a container and starts it, as `docker run --detach` does, and gives its ID. An image that isn't there
        /// is pulled first, so it may take up to the settings' `longTimeout`, 10 minutes by default.
        ///
        /// It returns when the container has started, which is before the program in it is ready. A container that can't
        /// be started, such as when its port is taken, is removed again. `docker run` would leave it, and the next try
        /// would find its name taken.
        @discardableResult
        func launch(_ container: NewContainer) async throws(Error) -> String
        func start(_ container: String) async throws(Error)
        /// Asks the container to stop. Docker ends it when it still runs 10 seconds later, or after another time that the
        /// container was made with. So this may take up to the settings' `longTimeout`, 10 minutes by default.
        func stop(_ container: String) async throws(Error)
        /// Stops the container, as `stop` does, and starts it.
        func restart(_ container: String) async throws(Error)
        /// Removes a container with the files in it. Its volumes stay. One that runs throws `inUse`, unless `force`
        /// ends it first. With `force`, one that is already gone is no error.
        func remove(_ container: String, force: Bool) async throws(Error)
        /// Runs a command in a container that runs. The exit code of the command is part of the answer: only a command
        /// that couldn't be started throws. The arguments go to it one by one, without a shell.
        ///
        /// `input` is what the command can read, up to 2 GB. `timeout` is the limit of this call; nil is the settings'
        /// `timeout`. A call that is cancelled or takes too long stops waiting, but the command in the container goes on.
        func execute(
            _ command: [String], in container: String, input: Data, timeout: TimeInterval?
        ) async throws(Error) -> Execution
        /// The newest lines that a container printed, up to `limit`, the oldest of them first. A `limit` of `Int.max`
        /// reads every line, and 0 or less none.
        func logs(of container: String, limit: Int) async throws(Error) -> [LogLine]

        /// The images that have a name, the newest first.
        func images() async throws(Error) -> [Image]
        /// Throws `notFound` when there is no such image. It doesn't ask a registry.
        func image(_ image: String) async throws(Error) -> Image
        func pull(_ image: String) async throws(Error)
        /// Sends an image to the registry in its name: "ghcr.io/ann/app:1" goes to ghcr.io. `tag` gives it such a name.
        func push(_ image: String) async throws(Error)
        /// Builds the Dockerfile of a folder, and gives the ID of the image. `tag` is a name for it, such as "app:1".
        /// `options` go to `docker build` as they are, such as `["--target", "test"]`: paths in them start at the folder.
        ///
        /// When a step fails, it throws `failed`. The error underneath, a `CommandFailure`, has the output of the steps.
        @discardableResult
        func build(at folder: URL, tag: String?, options: [String]) async throws(Error) -> String
        /// Gives an image one more name.
        func tag(_ image: String, as name: String) async throws(Error)
        /// Removes a name of an image and, with its last name, the image. One that a container uses throws `inUse`.
        func removeImage(_ image: String, force: Bool) async throws(Error)

        /// Runs any other docker command, and gives what it printed. When docker fails, it throws, as the other calls do.
        ///
        /// `input` is what the command can read, up to 2 GB. `timeout` is the limit of this call; nil is the settings'
        /// `timeout`. `directory` is the folder that the command starts in, which `docker compose` needs; nil is the
        /// app's own. The arguments go to docker one by one, as they are: put a name from outside the app after `--`, or
        /// one that starts with "-" is an option.
        func run(_ arguments: [String], input: Data, timeout: TimeInterval?, at directory: URL?) async throws(Error) -> Data
    }
}

// The short forms: no force, 100 lines, no input, and the settings' timeout. A requirement can't have default arguments,
// and an extension method with a requirement's full signature would become its default implementation, and call itself.
extension Docker.Client {
    /// The containers that run or are paused, the newest first.
    public func containers() async throws(Docker.Error) -> [Docker.Container] {
        try await containers(includingStopped: false)
    }

    /// Removes a container that doesn't run, with the files in it. Its volumes stay.
    public func remove(_ container: String) async throws(Docker.Error) {
        try await remove(container, force: false)
    }

    /// Runs a command in a container that runs, without input.
    public func execute(_ command: [String], in container: String) async throws(Docker.Error) -> Docker.Execution {
        try await execute(command, in: container, input: Data(), timeout: nil)
    }

    /// Runs a command in a container that runs. It can read `input`.
    public func execute(_ command: [String], in container: String, input: Data) async throws(Docker.Error) -> Docker.Execution {
        try await execute(command, in: container, input: input, timeout: nil)
    }

    /// Runs a command in a container that runs, without input and with a time limit of its own.
    public func execute(
        _ command: [String], in container: String, timeout: TimeInterval
    ) async throws(Docker.Error) -> Docker.Execution {
        try await execute(command, in: container, input: Data(), timeout: timeout)
    }

    /// The 100 newest lines that a container printed, the oldest of them first.
    public func logs(of container: String) async throws(Docker.Error) -> [Docker.LogLine] {
        try await logs(of: container, limit: 100)
    }

    /// Builds the Dockerfile of a folder into an image of this name, and gives its ID.
    @discardableResult
    public func build(at folder: URL, tag: String) async throws(Docker.Error) -> String {
        try await build(at: folder, tag: tag, options: [])
    }

    /// Removes a name of an image and, with its last name, the image.
    public func removeImage(_ image: String) async throws(Docker.Error) {
        try await removeImage(image, force: false)
    }

    /// Runs any other docker command, without input.
    public func run(_ arguments: [String]) async throws(Docker.Error) -> Data {
        try await run(arguments, input: Data(), timeout: nil, at: nil)
    }

    /// Runs any other docker command, which can read `input`.
    public func run(_ arguments: [String], input: Data) async throws(Docker.Error) -> Data {
        try await run(arguments, input: input, timeout: nil, at: nil)
    }

    /// Runs any other docker command, without input and with a time limit of its own.
    public func run(_ arguments: [String], timeout: TimeInterval) async throws(Docker.Error) -> Data {
        try await run(arguments, input: Data(), timeout: timeout, at: nil)
    }

    /// Runs any other docker command in a folder, without input.
    public func run(_ arguments: [String], at directory: URL) async throws(Docker.Error) -> Data {
        try await run(arguments, input: Data(), timeout: nil, at: directory)
    }

    /// Runs any other docker command in a folder, without input and with a time limit of its own.
    public func run(_ arguments: [String], timeout: TimeInterval, at directory: URL) async throws(Docker.Error) -> Data {
        try await run(arguments, input: Data(), timeout: timeout, at: directory)
    }
}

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
    /// What can be done with containers. Each is given by its name or by its ID.
    public protocol Client: Sendable {
        /// Whether docker is on this Mac. Looks at the disk only: the engine can still be off, which `engine` tells.
        var isInstalled: Bool { get }
        /// The engine that docker talks to. Throws `engineNotRunning` when none answers.
        func engine() async throws(Error) -> Engine

        /// The containers, the newest first: the ones that run or are paused and, with `includingStopped`, all of them.
        func containers(includingStopped: Bool) async throws(Error) -> [Container]
        /// Throws `notFound` when there is no such container.
        func container(_ container: String) async throws(Error) -> Container

        /// Runs any other docker command, and gives what it printed. When docker fails, it throws, as the other calls do.
        ///
        /// `input` is what the command can read, up to 2 GB. `timeout` is the limit of this call; nil is the settings'
        /// `timeout`. `directory` is the folder that the command starts in, which `docker compose` needs; nil is the
        /// app's own. The arguments go to docker one by one, as they are: put a name from outside the app after `--`, or
        /// one that starts with "-" is an option.
        func run(_ arguments: [String], input: Data, timeout: TimeInterval?, at directory: URL?) async throws(Error) -> Data
    }
}

// The short forms: no input, and the settings' timeout. A requirement can't have default arguments,
// and an extension method with a requirement's full signature would become its default implementation, and call itself.
extension Docker.Client {
    /// The containers that run or are paused, the newest first.
    public func containers() async throws(Docker.Error) -> [Docker.Container] {
        try await containers(includingStopped: false)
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

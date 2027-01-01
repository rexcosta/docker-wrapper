extension Docker {
    /// What every method of `Docker.Client` throws.
    public enum Error: Swift.Error, Equatable {
        case dockerMissing
        /// docker is here, but no engine answers it: Docker Desktop, OrbStack or Colima isn't started.
        case engineNotRunning
        /// There is no such container, image, volume or network, here or in the registry. Has docker's words.
        case notFound(String)
        /// The container has to run for this.
        case containerNotRunning
        /// Another container has this name.
        case nameTaken
        /// Another container or program has a port that this container wants to open.
        case portTaken
        /// Something still needs it: a container that runs can't be removed, nor an image that a container was made
        /// from. Has docker's words. Often, `force` helps.
        case inUse(String)
        /// The registry refused the login, or docker has none for it. Registries often say the same of an image that
        /// doesn't exist.
        case authenticationFailed
        /// docker asked a question that only a person at a terminal can answer.
        case needsTerminal
        /// No answer in time: docker may still have done part of it.
        case timedOut
        /// A method added later that this client doesn't implement. Names the method.
        case notSupported(String)
        /// The task was cancelled.
        case cancelled
        /// Anything else: docker's words, and the error underneath when there is one. When a command failed, that is a
        /// `CommandFailure`.
        case failed(String, underlying: (any Swift.Error)? = nil)

        /// Words an app can show to people.
        public var message: String {
            switch self {
            case .dockerMissing: "Docker is not installed"
            case .engineNotRunning: "Docker is not running"
            case .notFound(let message), .inUse(let message), .failed(let message, _): message
            case .containerNotRunning: "The container is not running"
            case .nameTaken: "Another container already has this name"
            case .portTaken: "Another container or program already uses this port"
            case .authenticationFailed: "The registry refused the login, or has no such image"
            case .needsTerminal: "docker needed a terminal to ask a question"
            case .timedOut: "docker took too long"
            case .notSupported(let method): "\(method) is not supported"
            case .cancelled: "Cancelled"
            }
        }

        /// Compares the case and its words. `underlying` is left out: errors can't be compared.
        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.parts == rhs.parts }

        /// The case and its words. There is an arm for each case and no `default`, so a new case can't be forgotten here.
        private var parts: [String] {
            switch self {
            case .dockerMissing: ["dockerMissing"]
            case .engineNotRunning: ["engineNotRunning"]
            case .notFound(let words): ["notFound", words]
            case .containerNotRunning: ["containerNotRunning"]
            case .nameTaken: ["nameTaken"]
            case .portTaken: ["portTaken"]
            case .inUse(let words): ["inUse", words]
            case .authenticationFailed: ["authenticationFailed"]
            case .needsTerminal: ["needsTerminal"]
            case .timedOut: ["timedOut"]
            case .notSupported(let method): ["notSupported", method]
            case .cancelled: ["cancelled"]
            case .failed(let words, _): ["failed", words]
            }
        }
    }

    /// A docker command that failed, with everything it said about it. It is underneath `Error.failed`, whose message is
    /// one line of it.
    public struct CommandFailure: Swift.Error, Hashable {
        public let exitCode: Int
        /// All that docker wrote to standard error and, for a build, the output of its steps.
        public let errors: String

        public init(exitCode: Int, errors: String) {
            self.exitCode = exitCode
            self.errors = errors
        }
    }
}

import Foundation

extension Docker {
    /// What a package user can change in the docker client, for `Docker.client(settings:)`. Start from `defaults` and
    /// change only what you need. Times are in seconds: a time under 1 second, or NaN, becomes 1 second, and `.infinity`
    /// means no limit.
    public struct Settings: Sendable, Equatable {
        /// Whether docker and what it starts (SSH, a program that keeps the logins) share the app's terminal. Off:
        /// nothing waits for a person. On, for a command-line tool: SSH may ask there for a passphrase, a call waits for
        /// the answer up to its time limit, and Ctrl-C stops docker too. Off by default.
        public var usesTerminal: Bool
        /// For commands that are quick, such as `containers` and `start`, and for `execute`: 30 seconds by default.
        public var timeout: TimeInterval { didSet { timeout = timeout.asTimeLimit } }
        /// For `pull`, `push`, `build` and `launch`, which may move large images, and for `stop` and `restart`, which
        /// wait for the container: 10 minutes by default.
        public var longTimeout: TimeInterval { didSet { longTimeout = longTimeout.asTimeLimit } }
        /// The engine to use, by the name of its docker context, such as "orbstack". `docker context ls` lists them. nil
        /// by default: the one that the person uses.
        public var context: String?
        /// A certain docker, such as one inside the app. Only that one counts then: while it isn't there, `isInstalled`
        /// is false and each call throws `dockerMissing`. nil by default: the docker that is found on this Mac.
        public var executable: URL?
        /// All that docker gets as its environment, besides a few values of the package: its hints are off, and its
        /// `PATH` gets the folders where its programs can be. Without `HOME`, docker doesn't find the person's contexts
        /// and logins. nil by default: the app's own environment.
        public var environment: [String: String]?

        public init(
            usesTerminal: Bool = false, timeout: TimeInterval = 30, longTimeout: TimeInterval = 600, context: String? = nil,
            executable: URL? = nil, environment: [String: String]? = nil
        ) {
            self.usesTerminal = usesTerminal
            self.timeout = timeout.asTimeLimit
            self.longTimeout = longTimeout.asTimeLimit
            self.context = context
            self.executable = executable
            self.environment = environment
        }

        /// No terminal, the limits each field names, and the docker, the context and the environment of this Mac.
        public static let defaults = Settings()
    }
}

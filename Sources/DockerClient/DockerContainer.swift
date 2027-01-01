import Foundation

extension Docker {
    /// A container, as it was when docker was asked.
    public struct Container: Sendable, Hashable, Identifiable {
        public enum State: String, Sendable, Hashable, CaseIterable {
            /// Made, but never started.
            case created
            case running, paused
            /// It stopped, and docker is about to start it again.
            case restarting
            case removing
            /// It stopped: `exitCode` says how.
            case exited
            /// Docker couldn't remove all of it.
            case dead
        }

        /// What the health check of the image, or of the container, says.
        public enum Health: String, Sendable, Hashable, CaseIterable { case starting, healthy, unhealthy }

        /// The full ID.
        public let id: String
        public let name: String
        /// The image, as it was named when the container was made, such as "postgres:17". Today, the name can belong to
        /// a newer image: `imageID` is the one that the container has.
        public let image: String
        public let imageID: String
        /// The program in the container, and its arguments.
        public let command: [String]
        public let state: State
        /// nil when there is no health check.
        public let health: Health?
        /// How its last run ended: 0 when all went well. nil while it runs, and before its first run.
        public let exitCode: Int?
        public let created: Date
        /// When it last started. nil before its first run.
        public let started: Date?
        /// When it last stopped. nil before that.
        public let finished: Date?
        /// The ports that are open outside of the container, sorted. None while it is stopped. One that is open on every
        /// address can be there twice: for IPv4 ("0.0.0.0") and for IPv6 ("::").
        public let ports: [Port]
        /// Docker Compose writes here what a container belongs to: "com.docker.compose.project" and
        /// "com.docker.compose.service".
        public let labels: [String: String]

        public init(
            id: String, name: String, image: String, imageID: String, command: [String], state: State, health: Health?,
            exitCode: Int?, created: Date, started: Date?, finished: Date?, ports: [Port], labels: [String: String]
        ) {
            self.id = id
            self.name = name
            self.image = image
            self.imageID = imageID
            self.command = command
            self.state = state
            self.health = health
            self.exitCode = exitCode
            self.created = created
            self.started = started
            self.finished = finished
            self.ports = ports
            self.labels = labels
        }
    }

    /// A port of a container that is open outside of it.
    public struct Port: Sendable, Hashable {
        public enum Transport: String, Sendable, Hashable { case tcp, udp, sctp }

        /// The port outside of the container. For a new container, 0 is a free one that docker picks. The client's
        /// `container(_:)` then tells which.
        public var host: Int
        /// The port that the program in the container listens on.
        public var container: Int
        /// The address that it is open on. "127.0.0.1" is only this computer, and "0.0.0.0" the whole network too.
        public var address: String
        public var transport: Transport

        /// Only this computer can reach the port, unless `address` says more: docker itself would open it to the whole
        /// network.
        public init(host: Int, container: Int, address: String = "127.0.0.1", transport: Transport = .tcp) {
            self.host = host
            self.container = container
            self.address = address
            self.transport = transport
        }
    }

    /// What a command in a container gave.
    public struct Execution: Sendable, Hashable {
        /// The exit code of the command: 0 when all went well.
        public let exitCode: Int
        /// What it wrote to standard output.
        public let output: Data
        /// What it wrote to standard error.
        public let errors: String

        public init(exitCode: Int, output: Data, errors: String) {
            self.exitCode = exitCode
            self.output = output
            self.errors = errors
        }
    }
}

/// What `docker container inspect` says about a container. The rest of its answer is left out.
struct ContainerAnswer: Decodable {
    struct State: Decodable {
        struct Health: Decodable {
            var status: String
            enum CodingKeys: String, CodingKey { case status = "Status" }
        }

        var status: String
        var running: Bool
        var exitCode: Int
        var startedAt: String
        var finishedAt: String
        var health: Health?
        enum CodingKeys: String, CodingKey {
            case status = "Status", running = "Running", exitCode = "ExitCode", startedAt = "StartedAt"
            case finishedAt = "FinishedAt", health = "Health"
        }
    }

    struct Config: Decodable {
        var image: String
        var labels: [String: String]?
        enum CodingKeys: String, CodingKey { case image = "Image", labels = "Labels" }
    }

    struct Network: Decodable {
        struct Binding: Decodable {
            var address: String
            var port: String
            enum CodingKeys: String, CodingKey { case address = "HostIp", port = "HostPort" }
        }

        /// By the port in the container, such as "80/tcp". null for one that isn't open outside.
        var ports: [String: [Binding]?]?
        enum CodingKeys: String, CodingKey { case ports = "Ports" }
    }

    var id: String
    /// With a "/" before it.
    var name: String
    var created: String
    var program: String
    var arguments: [String]
    var imageID: String
    var state: State
    var config: Config
    var network: Network?
    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", created = "Created", program = "Path", arguments = "Args", imageID = "Image"
        case state = "State", config = "Config", network = "NetworkSettings"
    }
}

extension Docker.Container {
    init(_ answer: ContainerAnswer) {
        // A state that a later docker may add is one of these two for an app.
        let state = State(rawValue: answer.state.status) ?? (answer.state.running ? .running : .exited)
        let finished = Date(docker: answer.state.finishedAt)
        self.init(
            id: answer.id, name: answer.name.hasPrefix("/") ? String(answer.name.dropFirst()) : answer.name,
            image: answer.config.image, imageID: answer.imageID, command: [answer.program] + answer.arguments,
            state: state, health: answer.state.health.flatMap { Health(rawValue: $0.status) },
            exitCode: finished == nil || state == .running || state == .paused ? nil : answer.state.exitCode,
            created: Date(docker: answer.created) ?? .distantPast, started: Date(docker: answer.state.startedAt),
            finished: finished, ports: Docker.Port.list(answer.network?.ports ?? [:]), labels: answer.config.labels ?? [:]
        )
    }
}

extension Docker.Port {
    fileprivate static func list(_ ports: [String: [ContainerAnswer.Network.Binding]?]) -> [Docker.Port] {
        let ports = ports.flatMap { name, bindings -> [Docker.Port] in
            let parts = name.split(separator: "/")   // "80/tcp"
            guard parts.count == 2, let container = Int(parts[0]), let transport = Transport(rawValue: String(parts[1])) else { return [] }
            return (bindings ?? []).compactMap { binding in
                Int(binding.port).map { Docker.Port(host: $0, container: container, address: binding.address, transport: transport) }
            }
        }
        return ports.sorted {
            ($0.container, $0.transport.rawValue, $0.address, $0.host) < ($1.container, $1.transport.rawValue, $1.address, $1.host)
        }
    }
}

extension Date {
    /// Reads a time as docker writes it, such as "2026-12-31T19:38:55.212011324Z". nil for text that is none, and for the
    /// year 1, which docker writes when there is no time.
    init?(docker text: some StringProtocol) {
        // `.iso8601` reads whole seconds, so the fraction is added to them.
        let seconds = text.prefix { $0 != "." }
        let fraction = text.dropFirst(seconds.count).prefix { $0 == "." || $0.isNumber }
        let zone = text.dropFirst(seconds.count + fraction.count)
        guard !seconds.hasPrefix("0001-"), let date = try? Date(String(seconds) + String(zone), strategy: .iso8601) else { return nil }
        self = date.addingTimeInterval(Double("0" + fraction) ?? 0)
    }
}

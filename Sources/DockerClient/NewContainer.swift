import Foundation

extension Docker {
    /// A container to make, for `launch`. Only the image is needed.
    public struct NewContainer: Sendable, Hashable {
        /// Such as "postgres:17". Without a tag, docker takes "latest".
        public var image: String
        /// nil: docker makes one up.
        public var name: String?
        /// The command that runs in it, without a shell. Empty: the image's own.
        public var command: [String]
        /// Variables for the command. Everybody who can use docker on this computer can read them.
        public var environment: [String: String]
        public var ports: [Port]
        public var mounts: [Mount]
        public var labels: [String: String]
        /// Whether docker removes the container when it stops. Its output is gone then too.
        public var isRemovedWhenStopped: Bool
        /// Any other options of `docker container create`, as they are, such as `["--memory", "512m"]`.
        public var options: [String]

        public init(
            image: String, name: String? = nil, command: [String] = [], environment: [String: String] = [:],
            ports: [Port] = [], mounts: [Mount] = [], labels: [String: String] = [:], isRemovedWhenStopped: Bool = false,
            options: [String] = []
        ) {
            self.image = image
            self.name = name
            self.command = command
            self.environment = environment
            self.ports = ports
            self.mounts = mounts
            self.labels = labels
            self.isRemovedWhenStopped = isRemovedWhenStopped
            self.options = options
        }
    }

    /// A folder or a volume that a container sees among its own files.
    public struct Mount: Sendable, Hashable {
        public enum Source: Sendable, Hashable {
            /// A folder or a file on this Mac or, with an engine on another computer, there. It has to exist.
            case folder(URL)
            /// A volume, by its name: files that docker keeps when the container goes. Docker makes it when there is
            /// none.
            case volume(String)
        }

        public var source: Source
        /// Where the container sees it, such as "/var/lib/postgresql/data".
        public var path: String
        public var isReadOnly: Bool

        public init(_ source: Source, at path: String, isReadOnly: Bool = false) {
            self.source = source
            self.path = path
            self.isReadOnly = isReadOnly
        }
    }
}

extension Docker.NewContainer {
    /// For `docker container create`. Each value is in one argument with its option, so one that starts with "-" is no
    /// option of its own.
    var arguments: [String] {
        var arguments = name.map { ["--name=\($0)"] } ?? []
        if isRemovedWhenStopped { arguments.append("--rm") }
        arguments += ports.map { "--publish=\($0.option)" }
        arguments += mounts.map { "--mount=\($0.option)" }
        arguments += environment.sorted { $0.key < $1.key }.map { "--env=\($0)=\($1)" }
        arguments += labels.sorted { $0.key < $1.key }.map { "--label=\($0)=\($1)" }
        return arguments + options + ["--", image] + command
    }
}

extension Docker.Port {
    /// For `--publish`, such as "127.0.0.1:8080:80/tcp".
    fileprivate var option: String {
        let address = address.contains(":") ? "[\(address)]" : address   // IPv6
        return "\(address):\(host):\(container)/\(transport.rawValue)"
    }
}

extension Docker.Mount {
    /// For `--mount`, which docker reads as a line of CSV: in quotes, a path can have any character. The shorter
    /// `--volume` can't take a path with a colon, and makes a folder that isn't there.
    fileprivate var option: String {
        func quoted(_ text: String) -> String { "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\"" }
        let source = switch source {
        case .folder(let url): "type=bind," + quoted("source=\(url.path(percentEncoded: false))")
        case .volume(let name): "type=volume," + quoted("source=\(name)")
        }
        return source + "," + quoted("target=\(path)") + (isReadOnly ? ",readonly" : "")
    }
}

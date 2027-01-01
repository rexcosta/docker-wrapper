extension Docker {
    /// The engine that runs the containers. On a Mac, it is in a small Linux of its own.
    public struct Engine: Sendable, Hashable {
        /// Such as "29.1.3".
        public let version: String
        /// The version of its API, such as "1.52".
        public let apiVersion: String
        /// The product that it is part of, with its version. Empty when it doesn't say.
        public let product: String
        /// Of the containers that it runs, such as "linux".
        public let operatingSystem: String
        /// Of the containers that it runs, such as "arm64".
        public let architecture: String

        public init(version: String, apiVersion: String, product: String, operatingSystem: String, architecture: String) {
            self.version = version
            self.apiVersion = apiVersion
            self.product = product
            self.operatingSystem = operatingSystem
            self.architecture = architecture
        }
    }
}

/// The server's part of what `docker version` says.
struct EngineAnswer: Decodable {
    struct Platform: Decodable {
        var name: String
        enum CodingKeys: String, CodingKey { case name = "Name" }
    }

    var version: String
    var apiVersion: String
    var platform: Platform?
    var operatingSystem: String
    var architecture: String
    enum CodingKeys: String, CodingKey {
        case version = "Version", apiVersion = "ApiVersion", platform = "Platform", operatingSystem = "Os"
        case architecture = "Arch"
    }
}

extension Docker.Engine {
    init(_ answer: EngineAnswer) {
        self.init(
            version: answer.version, apiVersion: answer.apiVersion, product: answer.platform?.name ?? "",
            operatingSystem: answer.operatingSystem, architecture: answer.architecture
        )
    }
}

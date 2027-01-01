import Foundation

extension Docker {
    /// An image that the engine has.
    public struct Image: Sendable, Hashable, Identifiable {
        /// Such as "sha256:76f7b08e…".
        public let id: String
        /// Its names, such as "postgres:17". None: it was pulled by its digest.
        public let tags: [String]
        /// Its names in registries, by content, such as "postgres@sha256:76f7b08e…".
        public let digests: [String]
        /// nil when the image doesn't say.
        public let created: Date?
        /// In bytes.
        public let size: Int64
        /// Of the programs in it, such as "linux".
        public let operatingSystem: String
        /// Of the programs in it, such as "arm64".
        public let architecture: String

        public init(
            id: String, tags: [String], digests: [String], created: Date?, size: Int64, operatingSystem: String,
            architecture: String
        ) {
            self.id = id
            self.tags = tags
            self.digests = digests
            self.created = created
            self.size = size
            self.operatingSystem = operatingSystem
            self.architecture = architecture
        }
    }
}

/// What `docker image inspect` says about an image. The rest of its answer is left out.
struct ImageAnswer: Decodable {
    var id: String
    var tags: [String]?
    var digests: [String]?
    var created: String?
    var size: Int64?
    var operatingSystem: String?
    var architecture: String?
    enum CodingKeys: String, CodingKey {
        case id = "Id", tags = "RepoTags", digests = "RepoDigests", created = "Created", size = "Size"
        case operatingSystem = "Os", architecture = "Architecture"
    }
}

extension Docker.Image {
    init(_ answer: ImageAnswer) {
        self.init(
            id: answer.id, tags: answer.tags ?? [], digests: answer.digests ?? [],
            created: answer.created.flatMap { Date(docker: $0) }, size: answer.size ?? 0,
            operatingSystem: answer.operatingSystem ?? "", architecture: answer.architecture ?? ""
        )
    }
}

import Foundation
import Testing
@testable import DockerClient

@Suite struct ImagesTests {
    /// Recorded from Docker 29.10, without most of what isn't read. The second one is what an image has at the least.
    private let recorded = """
        [{"Id":"sha256:76f7","RepoTags":["busybox:test","localhost:5000/lab/busybox:1"],"RepoDigests":["busybox@sha256:76f7"],
          "Created":"2026-12-31T19:38:51.168815084Z","Config":{"Env":["PATH=/bin"],"Cmd":["sh"]},
          "Architecture":"arm64","Os":"linux","Size":2998960},
         {"Id":"sha256:0000","RepoTags":[],"RepoDigests":null},
         {"Id":"sha256:a192","RepoTags":["shop:1"],"RepoDigests":[],"Created":"2026-12-31T19:40:00Z","Architecture":"amd64","Os":"linux","Size":3000000000}]
        """

    @Test func eachFieldIsReadAndTheNewestIsFirst() async throws {
        let runner = StubRunner()
        // One with two names is listed twice.
        runner.answers = [.printed("sha256:76f7\nsha256:0000\nsha256:76f7\nsha256:a192\n"), .printed(recorded)]
        #expect(try await runner.client.images() == [
            Docker.Image(
                id: "sha256:a192", tags: ["shop:1"], digests: [], created: Date(timeIntervalSince1970: 1_798_746_000), size: 3_000_000_000,
                operatingSystem: "linux", architecture: "amd64"
            ),
            Docker.Image(
                id: "sha256:76f7", tags: ["busybox:test", "localhost:5000/lab/busybox:1"], digests: ["busybox@sha256:76f7"],
                created: Date(seconds: 1_798_745_931, plus: 0.168815084), size: 2_998_960, operatingSystem: "linux", architecture: "arm64"
            ),
            Docker.Image(id: "sha256:0000", tags: [], digests: [], created: nil, size: 0, operatingSystem: "", architecture: ""),
        ])
        #expect(runner.calls.map(\.arguments) == [
            ["image", "ls", "--quiet", "--no-trunc", "--filter=dangling=false"],
            ["image", "inspect", "--", "sha256:76f7", "sha256:0000", "sha256:a192"],
        ])
    }

    @Test func eachCallRunsItsCommandWithTheNameAfterTheOptions() async throws {
        let runner = StubRunner()
        try await runner.client.pull("postgres:17")
        try await runner.client.push("ghcr.io/ann/shop:1")
        try await runner.client.tag("shop:1", as: "ghcr.io/ann/shop:1")
        try await runner.client.removeImage("shop:1")
        try await runner.client.removeImage("shop:1", force: true)
        #expect(runner.calls.map(\.arguments) == [
            ["image", "pull", "--quiet", "--", "postgres:17"], ["image", "push", "--quiet", "--", "ghcr.io/ann/shop:1"],
            ["image", "tag", "--", "shop:1", "ghcr.io/ann/shop:1"], ["image", "rm", "--", "shop:1"],
            ["image", "rm", "--force", "--", "shop:1"],
        ])
    }

    /// With a program in the place of docker, which writes the ID where it is told to.
    @Test func aBuildRunsInItsFolderAndGivesTheID() async throws {
        let folder = try TemporaryFolder(), tools = try TemporaryFolder()
        let docker = try tools.writeProgram("docker", """
            #!/bin/sh
            printf 'sha256:f00d' > "${3#--iidfile=}"
            { pwd -P; shift 3; echo "$@"; } > "$(dirname "$0")/call"
            """)
        let client = Docker.client(settings: Docker.Settings(executable: docker))
        #expect(try await client.build(at: folder.url, tag: "shop:1") == "sha256:f00d")
        func call() throws -> [Substring] { try String(contentsOf: tools.url.appending(path: "call"), encoding: .utf8).split(separator: "\n") }
        #expect(try call()[0].hasSuffix(folder.url.lastPathComponent))
        #expect(try call()[1] == "--tag=shop:1 -- .")
        #expect(try await client.build(at: folder.url, tag: nil, options: ["--target", "test"]) == "sha256:f00d")
        #expect(try call()[1] == "--target test -- .")
        // Nothing stays in the temporary folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("docker-wrapper-") }
        #expect(!left.contains { file in (try? String(contentsOfFile: NSTemporaryDirectory() + "/" + file, encoding: .utf8)) == "sha256:f00d" })
    }

    /// The older builder writes the output of the steps to standard output, and BuildKit writes all to standard error.
    @Test func aBuildThatFailsHasBothOutputsUnderneath() async throws {
        let runner = StubRunner()
        runner.answers = [CommandResult(
            exitCode: 4, stdout: Data("Step 2/2 : RUN make\nmake: no rule\n".utf8),
            stderr: Data("DEPRECATED: The legacy builder is deprecated.\nThe command '/bin/sh -c make' returned a non-zero code: 4\n".utf8)
        )]
        let error = await #expect(throws: Docker.Error.self) { try await runner.client.build(at: URL(filePath: "/tmp"), tag: "shop:1") }
        #expect(error == .failed("The command '/bin/sh -c make' returned a non-zero code: 4"))
        guard case .failed(_, let underlying) = error else { return }
        let failure = try #require(underlying as? Docker.CommandFailure)
        #expect(failure.exitCode == 4)
        #expect(failure.errors.hasPrefix("Step 2/2 : RUN make\nmake: no rule\n"))
    }
}

@Suite struct RunTests {
    @Test func whatDockerPrintsComesBack() async throws {
        let runner = StubRunner()
        runner.answers = [.printed("local     data\n")]
        #expect(try await runner.client.run(["volume", "ls"]) == Data("local     data\n".utf8))
        #expect(runner.calls == [.init(arguments: ["volume", "ls"])])
    }

    /// Recorded from Docker 24.0 and 29.10. docker takes no for an answer, and says that all went well.
    @Test(arguments: ["", "Total reclaimed space: 0B\n"])
    func aQuestionThatNobodyAnsweredThrows(end: String) async throws {
        let runner = StubRunner()
        let printed = "WARNING! This will remove all stopped containers.\nAre you sure you want to continue? [y/N] " + end
        runner.answer = { .printed(printed) }
        await #expect(throws: Docker.Error.needsTerminal) { try await runner.client.run(["container", "prune"]) }
        // With input, the app has answered it.
        #expect(try await runner.client.run(["container", "prune"], input: Data("n\n".utf8)) == Data(printed.utf8))
    }

    @Test func aFailureIsNotReadFromWhatWasAskedFor() async {
        let runner = StubRunner()
        runner.answers = [CommandResult(exitCode: 1, stdout: Data("No such container: web\n".utf8))]
        await #expect(throws: Docker.Error.failed("docker exited with code 1")) { try await runner.client.run(["compose", "logs"]) }
    }
}

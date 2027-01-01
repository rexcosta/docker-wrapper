import Foundation
import Testing
@testable import DockerClient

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

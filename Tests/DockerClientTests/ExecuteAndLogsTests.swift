import Foundation
import Testing
@testable import DockerClient

@Suite struct ExecuteTests {
    @Test func theCommandGoesAfterTheContainer() async throws {
        let runner = StubRunner()
        _ = try await runner.client.execute(["ls", "-l"], in: "web")
        _ = try await runner.client.execute(["cat"], in: "web", input: Data("x".utf8))
        #expect(runner.calls == [
            .init(arguments: ["container", "exec", "--", "web", "ls", "-l"]),
            .init(arguments: ["container", "exec", "--interactive", "--", "web", "cat"], input: Data("x".utf8)),
        ])
    }

    @Test func theExitCodeOfTheCommandIsPartOfTheAnswer() async throws {
        let runner = StubRunner()
        runner.answers = [CommandResult(exitCode: 1, stdout: Data("half".utf8), stderr: Data("grep: x: No such file\n".utf8))]
        #expect(try await runner.client.execute(["grep", "a", "x"], in: "web") == Docker.Execution(exitCode: 1, output: Data("half".utf8), errors: "grep: x: No such file\n"))
    }

    /// docker's own exit code is 1 then, as if the command had given it.
    @Test(arguments: [
        ("Error response from daemon: No such container: web\n", Docker.Error.notFound("No such container: web")),
        ("Error response from daemon: container d239 is not running\n", .containerNotRunning),
        ("Error response from daemon: Container web is paused, unpause the container before exec\n", .failed("Container web is paused, unpause the container before exec")),
        ("Cannot connect to the Docker daemon at unix:///x.sock. Is the docker daemon running?\n", .engineNotRunning),
        ("failed to connect to the docker API at unix:///x.sock; check if the path is correct and if the daemon is running: dial unix /x.sock: connect: no such file or directory\n", .engineNotRunning),
    ])
    func dockersOwnFailureThrows(errors: String, expected: Docker.Error) async {
        let runner = StubRunner()
        runner.answers = [.failed(errors)]
        await #expect(throws: expected) { try await runner.client.execute(["true"], in: "web") }
    }

    /// Recorded from Docker 24.0 and 29.10. docker says it on standard output.
    @Test(arguments: [
        (126, "OCI runtime exec failed: exec failed: unable to start container process: exec: \"nosuch\": executable file not found in $PATH: unknown\r\n"),
        (127, "OCI runtime exec failed: exec failed: unable to start container process: exec: \"nosuch\": executable file not found in $PATH"),
    ] as [(Int32, String)])
    func aCommandThatIsMissingThrows(exitCode: Int32, output: String) async {
        let runner = StubRunner()
        runner.answers = [CommandResult(exitCode: exitCode, stdout: Data(output.utf8))]
        await #expect(throws: Docker.Error.failed(output.trimmingCharacters(in: .newlines))) { try await runner.client.execute(["nosuch"], in: "web") }
    }

    @Test func withoutACommandThereIsNothingToRun() async {
        let runner = StubRunner()
        await #expect(throws: Docker.Error.failed("There is no command to run")) { try await runner.client.execute([], in: "web") }
        #expect(runner.calls.isEmpty)
    }
}

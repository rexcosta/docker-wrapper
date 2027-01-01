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

@Suite struct LogsTests {
    private func lines(_ output: String, _ errors: String = "") -> [Docker.LogLine] {
        Docker.LogLine.list(output: Data(output.utf8), errors: Data(errors.utf8))
    }

    /// Recorded from Docker 29.10.
    @Test func bothOutputsComeBackInOrder() {
        let output = """
            2026-12-31T19:43:25.495031294Z one
            2026-12-31T19:43:25.495047764Z three
            2026-12-31T19:43:25.495051174Z\u{20}
            2026-12-31T19:43:25.495052204Z   indented
            2026-12-31T19:43:25.512053744Z last without newline
            """
        let read = lines(output, "2026-12-31T19:43:25.495040000Z two\n")
        #expect(read.map(\.text) == ["one", "two", "three", "", "  indented", "last without newline"])
        #expect(read.map(\.source) == [.output, .errors, .output, .output, .output, .output])
        #expect(read.first?.date == Date(seconds: 1_798_746_205, plus: 0.495031294))
        #expect(lines("").isEmpty)
    }

    @Test func aClockThatIsSetBackDoesntMixUpAnOutput() {
        let output = "2026-12-31T19:00:09.000000000Z a\n2026-12-31T19:00:01.000000000Z b\n2026-12-31T19:00:02.000000000Z c\n"
        #expect(lines(output, "2026-12-31T19:00:05.000000000Z x\n").map(\.text) == ["x", "a", "b", "c"])
    }

    @Test func aLineWithATimeInItKeepsIt() {
        let stamp = "2026-12-31T19:43:25.495031294Z"
        #expect(lines("\(stamp) copied \(stamp) here\n").map(\.text) == ["copied \(stamp) here"])
    }

    /// Docker writes the time of the line before each part, and here, the parts end inside a character.
    @Test func thePartsOfALongLineArePutTogether() {
        let text = [UInt8](String(repeating: "aé€", count: 7000).utf8), stamp = [UInt8]("2026-12-31T19:43:25.495031294Z ".utf8)
        var printed: [UInt8] = []
        for start in stride(from: 0, to: text.count, by: 16_384) { printed += stamp + text[start..<min(start + 16_384, text.count)] }
        let read = Docker.LogLine.list(output: Data(printed + [UInt8(ascii: "\n")]), errors: Data(printed + [UInt8(ascii: "\n")]))
        #expect(read.map(\.text) == Array(repeating: String(decoding: text, as: UTF8.self), count: 2))
        #expect(read.map(\.source) == [.output, .errors])
    }

    @Test func aTerminalsLineEndGoesAndTheRestStays() {
        #expect(lines("2026-12-31T19:43:27.741366324Z \u{1B}[1mone\u{1B}[0m\r\n2026-12-31T19:43:27.741407034Z 10%\r20%\r\n").map(\.text) == ["\u{1B}[1mone\u{1B}[0m", "10%\r20%"])
    }

    @Test func theLimitGoesToDocker() async throws {
        let runner = StubRunner()
        _ = try await runner.client.logs(of: "web")
        for limit in [7, 0, -3, .max] { _ = try await runner.client.logs(of: "web", limit: limit) }
        #expect(runner.calls.map(\.arguments) == ["100", "7", "0", "0", "all"].map { ["container", "logs", "--timestamps", "--tail=\($0)", "--", "web"] })
    }
}

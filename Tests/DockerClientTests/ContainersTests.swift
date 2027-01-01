import Foundation
import Testing
@testable import DockerClient

@Suite struct ContainersTests {
    /// Recorded from Docker 29.10, without most of what isn't read: one container that runs, one that stopped, and one that
    /// never ran. Docker 24.0 answers in the same form.
    private let recorded = """
        [{"Id":"b8d4ef44139cc6c13f5cad0f39444ec8006064abce7a8d279594f6b174da1162","Created":"2026-12-31T20:17:44.309561174Z",
          "Path":"sh","Args":["-c","sleep 100"],
          "State":{"Status":"running","Running":true,"Paused":false,"Restarting":false,"OOMKilled":false,"Dead":false,"Pid":11624,
            "ExitCode":0,"Error":"","StartedAt":"2026-12-31T20:17:44.324410104Z","FinishedAt":"0001-01-01T00:00:00Z",
            "Health":{"Status":"healthy","FailingStreak":0,"Log":[]}},
          "Image":"sha256:76f7b08e015ac213014cb5529a278e5e9fe907a5d26d3c4ed1671cf0616307a3","Name":"/shop-web-1","RestartCount":0,
          "Config":{"Hostname":"b8d4ef44139c","Image":"busybox:test",
            "Labels":{"com.docker.compose.project":"shop","com.docker.compose.service":"web","team":"a,b=c"}},
          "NetworkSettings":{"Ports":{"9000/udp":[{"HostIp":"127.0.0.1","HostPort":"9000"}],"90/tcp":null,
            "80/tcp":[{"HostIp":"0.0.0.0","HostPort":"8080"},{"HostIp":"::","HostPort":"8080"}]}}},
         {"Id":"197e9e40fd8ddce243c93d5740620fa1835d5a1288888a7d4e9a200b3943db56","Created":"2026-12-31T20:17:44.439327034Z",
          "Path":"sh","Args":["-c","exit 3"],
          "State":{"Status":"exited","Running":false,"ExitCode":3,"StartedAt":"2026-12-31T20:17:44.453119864Z","FinishedAt":"2026-12-31T20:17:44.518137474Z"},
          "Image":"sha256:76f7b08e015ac213014cb5529a278e5e9fe907a5d26d3c4ed1671cf0616307a3","Name":"/done",
          "Config":{"Image":"busybox:test","Labels":{}},"NetworkSettings":{"Ports":{}}},
         {"Id":"300302db83a61ade0bccb334135df4974f2061b3bddd907f4db91f8fc2bf49f7","Created":"2026-12-31T20:17:44.607335844Z",
          "Path":"true","Args":[],
          "State":{"Status":"created","Running":false,"ExitCode":0,"StartedAt":"0001-01-01T00:00:00Z","FinishedAt":"0001-01-01T00:00:00Z"},
          "Image":"sha256:76f7b08e015ac213014cb5529a278e5e9fe907a5d26d3c4ed1671cf0616307a3","Name":"/fresh",
          "Config":{"Image":"busybox:test","Labels":null},"NetworkSettings":{"Ports":null}}]
        """

    @Test func eachFieldIsRead() async throws {
        let runner = StubRunner()
        runner.answers = [.printed("b8d4\n197e\n3003\n"), .printed(recorded)]
        let containers = try await runner.client.containers(includingStopped: true)
        let image = "sha256:76f7b08e015ac213014cb5529a278e5e9fe907a5d26d3c4ed1671cf0616307a3"
        #expect(containers == [
            Docker.Container(
                id: "b8d4ef44139cc6c13f5cad0f39444ec8006064abce7a8d279594f6b174da1162", name: "shop-web-1", image: "busybox:test",
                imageID: image, command: ["sh", "-c", "sleep 100"], state: .running, health: .healthy, exitCode: nil,
                created: Date(seconds: 1_798_748_264, plus: 0.309561174), started: Date(seconds: 1_798_748_264, plus: 0.324410104),
                finished: nil,
                ports: [
                    .init(host: 8080, container: 80, address: "0.0.0.0"), .init(host: 8080, container: 80, address: "::"),
                    .init(host: 9000, container: 9000, address: "127.0.0.1", transport: .udp),
                ],
                labels: ["com.docker.compose.project": "shop", "com.docker.compose.service": "web", "team": "a,b=c"]
            ),
            Docker.Container(
                id: "197e9e40fd8ddce243c93d5740620fa1835d5a1288888a7d4e9a200b3943db56", name: "done", image: "busybox:test",
                imageID: image, command: ["sh", "-c", "exit 3"], state: .exited, health: nil, exitCode: 3,
                created: Date(seconds: 1_798_748_264, plus: 0.439327034), started: Date(seconds: 1_798_748_264, plus: 0.453119864),
                finished: Date(seconds: 1_798_748_264, plus: 0.518137474), ports: [], labels: [:]
            ),
            Docker.Container(
                id: "300302db83a61ade0bccb334135df4974f2061b3bddd907f4db91f8fc2bf49f7", name: "fresh", image: "busybox:test",
                imageID: image, command: ["true"], state: .created, health: nil, exitCode: nil,
                created: Date(seconds: 1_798_748_264, plus: 0.607335844), started: nil, finished: nil, ports: [], labels: [:]
            ),
        ])
        #expect(runner.calls.map(\.arguments) == [
            ["container", "ls", "--quiet", "--no-trunc", "--all"], ["container", "inspect", "--", "b8d4", "197e", "3003"],
        ])
    }

    @Test func onlyTheOnesThatRunAreListedUnlessAskedOtherwise() async throws {
        let runner = StubRunner()
        #expect(try await runner.client.containers().isEmpty)
        // Without any, there is nothing to inspect.
        #expect(runner.calls.map(\.arguments) == [["container", "ls", "--quiet", "--no-trunc"]])
    }

    /// Between the list and the question about them, a container can go.
    @Test func aContainerThatWentInTheMeantimeIsLeftOut() async throws {
        let runner = StubRunner()
        runner.answers = [
            .printed("gone1\nb8d4\n197e\n3003\ngone2\n"),
            CommandResult(
                exitCode: 1, stdout: Data(recorded.utf8),
                stderr: Data("Error response from daemon: No such container: gone1\nError response from daemon: No such container: gone2\n".utf8)
            ),
            .printed("b8d4\n"),
            CommandResult(exitCode: 1, stdout: Data("[]\n".utf8), stderr: Data("Cannot connect to the Docker daemon at unix:///x.sock. Is the docker daemon running?\n".utf8)),
        ]
        #expect(try await runner.client.containers(includingStopped: true).map(\.name) == ["shop-web-1", "done", "fresh"])
        // Another failure stays one.
        await #expect(throws: Docker.Error.engineNotRunning) { try await runner.client.containers() }
    }

    private func container(status: String, isRunning: Bool, exitCode: Int, finished: String, health: String? = nil) throws -> Docker.Container {
        let health = health.map { ",\"Health\":{\"Status\":\"\($0)\"}" } ?? ""
        let json = """
            {"Id":"a","Created":"2026-12-31T20:17:44Z","Path":"sh","Args":[],"Image":"b","Name":"/c","Config":{"Image":"d"},
             "State":{"Status":"\(status)","Running":\(isRunning),"ExitCode":\(exitCode),"StartedAt":"2026-12-31T20:17:44Z","FinishedAt":"\(finished)"\(health)}}
            """
        return try Docker.Container(JSONDecoder().decode(ContainerAnswer.self, from: Data(json.utf8)))
    }

    /// Docker keeps the exit code of the last run, and says 0 when there was none.
    @Test func theExitCodeIsTheOneOfTheLastRun() throws {
        let never = "0001-01-01T00:00:00Z", once = "2026-12-31T20:18:00.5Z"
        #expect(try container(status: "exited", isRunning: false, exitCode: 0, finished: once).exitCode == 0)
        #expect(try container(status: "restarting", isRunning: true, exitCode: 5, finished: once).exitCode == 5)
        #expect(try container(status: "running", isRunning: true, exitCode: 0, finished: once).exitCode == nil)
        #expect(try container(status: "paused", isRunning: true, exitCode: 0, finished: once).exitCode == nil)
        #expect(try container(status: "created", isRunning: false, exitCode: 0, finished: never).exitCode == nil)
    }

    @Test func eachStateAndHealthIsRead() throws {
        for state in Docker.Container.State.allCases {
            #expect(try container(status: state.rawValue, isRunning: false, exitCode: 0, finished: "").state == state)
        }
        for health in Docker.Container.Health.allCases {
            #expect(try container(status: "running", isRunning: true, exitCode: 0, finished: "", health: health.rawValue).health == health)
        }
        #expect(try container(status: "running", isRunning: true, exitCode: 0, finished: "", health: "none").health == nil)
        // One that a later docker may add.
        #expect(try container(status: "stopping", isRunning: true, exitCode: 0, finished: "").state == .running)
        #expect(try container(status: "gone", isRunning: false, exitCode: 0, finished: "").state == .exited)
    }

    @Test(arguments: [
        ("2026-12-31T20:17:44.309561174Z", Date(seconds: 1_798_748_264, plus: 0.309561174) as Date?),
        ("2026-12-31T20:17:44Z", Date(seconds: 1_798_748_264)), ("2026-12-31T21:17:44.5+01:00", Date(seconds: 1_798_748_264, plus: 0.5)),
        ("1970-01-01T00:00:00Z", Date(seconds: 0)), ("0001-01-01T00:00:00Z", nil), ("", nil), ("today", nil),
    ])
    func timesAreRead(text: String, date: Date?) {
        #expect(Date(docker: text) == date)
    }

    @Test func theEngineIsRead() async throws {
        let runner = StubRunner()
        runner.answers = [
            .printed(#"{"Platform":{"Name":"Docker Engine - Community"},"Version":"29.10.2","ApiVersion":"1.57","MinAPIVersion":"1.40","Os":"linux","Arch":"arm64","Components":[]}"# + "\n"),
            // docker prints this too when it finds no engine.
            CommandResult(exitCode: 1, stdout: Data("null\n".utf8), stderr: Data("Cannot connect to the Docker daemon at unix:///x.sock. Is the docker daemon running?\n".utf8)),
        ]
        #expect(try await runner.client.engine() == Docker.Engine(
            version: "29.10.2", apiVersion: "1.57", product: "Docker Engine - Community", operatingSystem: "linux", architecture: "arm64"
        ))
        await #expect(throws: Docker.Error.engineNotRunning) { try await runner.client.engine() }
    }
}

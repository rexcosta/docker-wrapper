import Foundation
import Testing
@testable import DockerClient

@Suite struct SettingsTests {
    @Test func theDefaultsAreTodaysLimits() {
        let defaults = Docker.Settings.defaults
        #expect(defaults == Docker.Settings())
        #expect(!defaults.usesTerminal)
        #expect([defaults.timeout, defaults.longTimeout] == [30, 600])
        #expect(defaults.context == nil)
    }

    @Test func quickCommandsGetTheTimeoutAndSlowOnesTheLongTimeout() async throws {
        let runner = StubRunner()
        runner.answer = { .printed("abc\n") }
        let client = runner.client(settings: Docker.Settings(timeout: 1, longTimeout: 2))
        _ = try? await client.engine()                                        // 1
        _ = try? await client.containers()                                    // list 1, inspect 1
        _ = try? await client.container("web")                                // 1
        try await client.launch(Docker.NewContainer(image: "busybox"))        // create 2, start 2
        try await client.start("web")                                         // 1
        try await client.stop("web")                                          // 2
        try await client.restart("web")                                       // 2
        try await client.remove("web")                                        // 1
        _ = try await client.execute(["true"], in: "web")                     // 1
        _ = try await client.logs(of: "web")                                  // 1
        _ = try? await client.images()                                        // list 1, inspect 1
        _ = try? await client.image("busybox")                                // 1
        try await client.pull("busybox")                                      // 2
        try await client.push("busybox")                                      // 2
        _ = try? await client.build(at: URL(filePath: "/tmp"), tag: "app")    // 2
        try await client.tag("busybox", as: "app")                            // 1
        try await client.removeImage("app")                                   // 1
        _ = try await client.run(["volume", "ls"])                            // 1
        #expect(runner.calls.map(\.timeout) == [1, 1, 1, 1, 2, 2, 1, 2, 2, 1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1])
    }

    @Test func aCallHasItsOwnTimeLimitOrTheOneOfTheSettings() async throws {
        let runner = StubRunner()
        let client = runner.client(settings: Docker.Settings(timeout: 5))
        let folder = URL(filePath: "/tmp/shop")
        _ = try await client.run(["compose", "up", "--detach"], timeout: 900, at: folder)
        _ = try await client.run(["compose", "ps"], at: folder)
        _ = try await client.run(["system", "df"], timeout: 60)
        _ = try await client.run(["load"], input: Data("x".utf8))
        _ = try await client.execute(["make", "test"], in: "web", timeout: 900)
        #expect(runner.calls == [
            .init(arguments: ["compose", "up", "--detach"], timeout: 900, directory: folder),
            .init(arguments: ["compose", "ps"], timeout: 5, directory: folder),
            .init(arguments: ["system", "df"], timeout: 60),
            .init(arguments: ["load"], input: Data("x".utf8), timeout: 5),
            .init(arguments: ["container", "exec", "--", "web", "make", "test"], timeout: 900),
        ])
    }

    /// Before the command, where docker takes it for each of them.
    @Test func eachCommandNamesTheContext() async throws {
        let runner = StubRunner()
        let client = runner.client(settings: Docker.Settings(context: "orbstack"))
        try await client.start("web")
        _ = try await client.run(["volume", "ls"])
        #expect(runner.calls.map(\.arguments) == [["--context=orbstack", "container", "start", "--", "web"], ["--context=orbstack", "volume", "ls"]])
    }

    @Test func theClientKeepsItsSettings() throws {
        let settings = Docker.Settings(usesTerminal: true, longTimeout: 1200, context: "colima")
        #expect(try #require(Docker.client(settings: settings) as? DockerCommandLine).settings == settings)
        #expect(try #require(Docker.client() as? DockerCommandLine).settings == .defaults)
    }

    @Test(arguments: [false, true])
    func theLiveClientGivesItsChoiceToEachCommand(usesTerminal: Bool) throws {
        let client = try #require(Docker.client(settings: Docker.Settings(usesTerminal: usesTerminal)) as? DockerCommandLine)
        #expect(try #require(client.runner as? ProcessRunner).usesTerminal == usesTerminal)
    }

    @Test func aMacWithoutDockerHasNone() async {
        let runner = StubRunner()
        let client = DockerCommandLine(runner: runner, locateDocker: { nil })
        #expect(!client.isInstalled)
        await #expect(throws: Docker.Error.dockerMissing) { try await client.containers() }
        #expect(runner.calls.isEmpty)
    }

    @Test func aChosenDockerCountsAsSoonAsItIsThere() async throws {
        let folder = try TemporaryFolder()
        let client = Docker.client(settings: Docker.Settings(executable: folder.url.appending(path: "docker")))
        #expect(!client.isInstalled)
        await #expect(throws: Docker.Error.dockerMissing) { try await client.run(["version"]) }
        try folder.writeProgram("docker", "#!/bin/sh\necho mine: $1\n")
        #expect(client.isInstalled)
        #expect(try await client.run(["version"]) == Data("mine: version\n".utf8))
    }

    @Test func aFolderIsNoDocker() throws {
        #expect(!Docker.client(settings: Docker.Settings(executable: try TemporaryFolder().url)).isInstalled)
    }

    /// What docker gets, as a program in its place prints it.
    private func environmentOfDocker(_ settings: Docker.Settings) async throws -> [String: String] {
        let folder = try TemporaryFolder()
        var settings = settings
        settings.executable = try folder.writeProgram("docker", "#!/bin/sh\nexec /usr/bin/env -0\n")
        let printed = try await Docker.client(settings: settings).run([])
        let pairs = String(decoding: printed, as: UTF8.self).split(separator: "\0").map { $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false) }
        var environment = Dictionary(uniqueKeysWithValues: pairs.map { (String($0[0]), String($0[1])) })
        // These come from the shell that runs the program.
        for name in ["PWD", "OLDPWD", "SHLVL", "_"] { environment[name] = nil }
        // The folder of this docker is another one each time.
        environment["PATH"] = environment["PATH"]?.replacing(":" + folder.url.path(percentEncoded: false).dropLast(), with: "")
        return environment
    }

    @Test func dockerGetsTheEnvironmentOfTheAppUnlessTheSettingsHaveOne() async throws {
        let apps = try await environmentOfDocker(Docker.Settings())
        #expect(apps["HOME"] == ProcessInfo.processInfo.environment["HOME"])
        #expect(apps["PATH"] == DockerLocator.searchPath(ProcessInfo.processInfo.environment["PATH"], chosen: nil))
        #expect(apps["DOCKER_CLI_HINTS"] == "false")

        let own = ["DOCKER_CLI_HINTS": "false", "DOCKER_CLI_HOOKS": "false", "PATH": DockerLocator.searchPath("/mine", chosen: nil)]
        #expect(try await environmentOfDocker(Docker.Settings(environment: ["PATH": "/mine", "MINE": "yes"])) == own.merging(["MINE": "yes"]) { $1 })
    }

    @Test func thePackagesOwnValuesWin() async throws {
        let environment = try await environmentOfDocker(Docker.Settings(environment: ["DOCKER_CLI_HINTS": "true", "DOCKER_CLI_HOOKS": "true"]))
        #expect([environment["DOCKER_CLI_HINTS"], environment["DOCKER_CLI_HOOKS"]] == ["false", "false"])
    }

    @Test func aTimeUnderOneSecondInTheSettingsIsOneSecond() {
        var settings = Docker.Settings(timeout: 0, longTimeout: .nan)
        #expect([settings.timeout, settings.longTimeout] == [1, 1])
        settings.timeout = 0.5
        settings.longTimeout = -1
        #expect([settings.timeout, settings.longTimeout] == [1, 1])
        settings.longTimeout = .infinity
        #expect(settings.longTimeout == .infinity)
    }
}

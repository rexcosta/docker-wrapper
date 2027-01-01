import Foundation
import Testing
@testable import DockerClient

/// What the live tests use, from the environment. They make containers, images and volumes with names of their own, and
/// remove them again. They leave the others alone.
enum Live {
    /// A small Linux image with a shell, such as "busybox". Without it, these tests don't run.
    static let image = ProcessInfo.processInfo.environment["DOCKER_WRAPPER_LIVE_IMAGE"]
    static let client = Docker.client()

    static func name(_ purpose: String) -> String { "docker-wrapper-\(purpose)-\(UUID().uuidString.prefix(8).lowercased())" }

    /// Launches a container that waits, gives its name to `body`, and removes it.
    static func withContainer(
        _ script: String = "", _ change: (inout Docker.NewContainer) -> Void = { _ in }, _ body: (String) async throws -> Void
    ) async throws {
        // `exec` and a trap: a shell or a sleep that is the first program of a container ignores the request to stop.
        let script = "\(script)\ntrap 'exit 0' TERM; while :; do sleep 0.1; done"
        var container = Docker.NewContainer(image: try #require(image), name: name("test"), command: ["sh", "-c", script])
        change(&container)
        let name = try #require(container.name)
        do {
            try await client.launch(container)
            try await body(name)
        } catch {
            try? await client.remove(name, force: true)
            throw error
        }
        try? await client.remove(name, force: true)
    }

    /// Waits up to 10 seconds until `isTrue`.
    static func wait(until isTrue: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while try await !isTrue() {
            try #require(ContinuousClock.now < deadline, "It took too long")
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}

@Suite(.enabled(if: Live.image != nil, "Set DOCKER_WRAPPER_LIVE_IMAGE to an image with a shell, such as busybox"))
struct LiveContainersTests {
    private let client = Live.client

    @Test func theEngineSaysWhatItIs() async throws {
        #expect(client.isInstalled)
        let engine = try await client.engine()
        #expect(engine.version.contains("."))
        #expect(engine.apiVersion.hasPrefix("1."))
        #expect(engine.operatingSystem == "linux")
        #expect(!engine.architecture.isEmpty)
    }

    @Test func withoutAnEngineEachCallSaysSo() async throws {
        let nowhere = "unix://" + NSTemporaryDirectory() + "no-engine.sock"
        let environment = ProcessInfo.processInfo.environment.merging(["DOCKER_HOST": nowhere, "DOCKER_CONTEXT": ""]) { $1 }
        let client = Docker.client(settings: Docker.Settings(environment: environment))
        #expect(client.isInstalled)
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.engine() }
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.containers() }
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.container("web") }
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.images() }
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.launch(Docker.NewContainer(image: "busybox")) }
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.execute(["true"], in: "web") }
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.logs(of: "web") }
        let folder = try TemporaryFolder()
        try folder.write("Dockerfile", "FROM scratch\nLABEL a=b\n")
        await #expect(throws: Docker.Error.engineNotRunning) { try await client.build(at: folder.url, tag: "nowhere") }
    }

    @Test func aLaunchedContainerIsAsItWasAskedFor() async throws {
        let image = try #require(Live.image), labels = ["plain": "yes", "comma": "1,b=2", "lines": "a\nb", "empty": ""]
        try await Live.withContainer("", {
            $0.ports = [.init(host: 0, container: 80), .init(host: 0, container: 53, transport: .udp)]
            $0.labels = labels
        }) { name async throws in
            let container = try await client.container(name)
            #expect(container.name == name)
            #expect(container.image == image)
            #expect(container.imageID == (try await client.image(image).id))
            #expect(container.command.starts(with: ["sh", "-c"]))
            #expect(container.state == .running)
            #expect(container.exitCode == nil && container.finished == nil && container.health == nil)
            #expect(abs(container.created.timeIntervalSinceNow) < 300)
            #expect(try #require(container.started) >= container.created)
            // The image and Docker Desktop can add their own.
            #expect(container.labels.merging(labels) { $1 } == container.labels)
            // Only this computer can reach them, and docker picked free ones.
            #expect(container.ports.map(\.container) == [53, 80])
            #expect(container.ports.map(\.transport) == [.udp, .tcp])
            #expect(container.ports.allSatisfy { $0.address == "127.0.0.1" && $0.host > 0 })
            // By its ID, and by the start of it, it is the same one.
            #expect(try await client.container(container.id) == container)
            #expect(try await client.container(String(container.id.prefix(12))).id == container.id)
        }
    }

    @Test func aContainerSeesItsVariablesAndItsFolders() async throws {
        // In the home folder: Colima shares no other one with its engine.
        let folder = try TemporaryFolder(in: #require(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first))
        // A name that `--mount` takes in quotes only.
        let odd = folder.url.appending(path: "it's, \"odd\" a=b", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        try Data("hello\n".utf8).write(to: odd.appending(path: "f.txt"))
        let volume = Live.name("volume")
        try await Live.withContainer("", {
            $0.environment = ["PLAIN": "1", "LINES": "a\nb", "ODD": "  a=b \"c\" $HOME,'", "EMPTY": ""]
            $0.mounts = [.init(.folder(odd), at: "/in", isReadOnly: true), .init(.volume(volume), at: "/keep me")]
        }) { name async throws in
            func sh(_ script: String) async throws -> Docker.Execution { try await client.execute(["sh", "-c", script], in: name) }
            #expect(try await sh("printf '%s|' \"$PLAIN\" \"$LINES\" \"$ODD\" \"$EMPTY\"").output == Data("1|a\nb|  a=b \"c\" $HOME,'||".utf8))
            #expect(try await sh("cat /in/f.txt").output == Data("hello\n".utf8))
            #expect(try await sh("touch /in/new").exitCode != 0)
            #expect(try await sh("echo kept > '/keep me/file'").exitCode == 0)
        }
        // The volume stays when the container goes.
        try await Live.withContainer("", { $0.mounts = [.init(.volume(volume), at: "/again")] }) { name async throws in
            #expect(try await client.execute(["cat", "/again/file"], in: name).output == Data("kept\n".utf8))
            await #expect(throws: Docker.Error.self) { try await client.run(["volume", "rm", "--", volume]) }
        }
        _ = try await client.run(["volume", "rm", "--", volume])
    }

    @Test func aContainerCanBeStoppedAndStartedAgain() async throws {
        try await Live.withContainer { name async throws in
            func isListed(_ includingStopped: Bool) async throws -> Bool {
                try await client.containers(includingStopped: includingStopped).contains { $0.name == name }
            }
            #expect(try await isListed(false))
            try await client.stop(name)
            try await client.stop(name)   // It is stopped already: no error.
            let stopped = try await client.container(name)
            #expect(stopped.state == .exited)
            #expect(stopped.exitCode == 0)
            #expect(try #require(stopped.finished) >= #require(stopped.started))
            #expect(try await !isListed(false))
            #expect(try await isListed(true))
            await #expect(throws: Docker.Error.containerNotRunning) { try await client.execute(["true"], in: name) }

            try await client.start(name)
            let again = try await client.container(name)
            #expect(again.state == .running && again.exitCode == nil)
            #expect(try #require(again.started) > #require(stopped.started))
            try await client.restart(name)
            #expect(try #require(await client.container(name).started) > #require(again.started))

            _ = try await client.run(["container", "pause", "--", name])
            #expect(try await client.container(name).state == .paused)
            #expect(try await isListed(false))
            await #expect(throws: Docker.Error.self) { try await client.remove(name) }
            _ = try await client.run(["container", "unpause", "--", name])
        }
    }

    @Test func aContainerThatRunsIsOnlyRemovedWithForce() async throws {
        try await Live.withContainer { name async throws in
            let error = await #expect(throws: Docker.Error.self) { try await client.remove(name) }
            guard case .inUse(let words) = error else { Issue.record("\(String(describing: error))"); return }
            #expect(words.contains("running"))
            try await client.remove(name, force: true)
            await #expect(throws: Docker.Error.notFound("No such container: \(name)")) { try await client.container(name) }
            try await client.remove(name, force: true)   // It is gone already: no error.
        }
    }

    @Test func aContainerThatIsNotThereIsNotFound() async throws {
        let name = Live.name("none"), missing = Docker.Error.notFound("No such container: \(name)")
        await #expect(throws: missing) { try await client.container(name) }
        await #expect(throws: missing) { try await client.start(name) }
        await #expect(throws: missing) { try await client.stop(name) }
        await #expect(throws: missing) { try await client.restart(name) }
        await #expect(throws: missing) { try await client.remove(name) }
        await #expect(throws: missing) { try await client.logs(of: name) }
        await #expect(throws: missing) { try await client.execute(["true"], in: name) }
    }

    /// Text from outside the app is a name, and never an option.
    @Test func aNameThatLooksLikeAnOptionIsAName() async throws {
        await #expect(throws: Docker.Error.notFound("No such container: --help")) { try await client.container("--help") }
        await #expect(throws: Docker.Error.notFound("No such container: --help")) { try await client.start("--help") }
        await #expect(throws: Docker.Error.notFound("No such container: --help")) { try await client.stop("--help") }
        await #expect(throws: Docker.Error.notFound("No such container: --help")) { try await client.remove("--help") }
        await #expect(throws: Docker.Error.notFound("No such container: --help")) { try await client.logs(of: "--help") }
        await #expect(throws: Docker.Error.notFound("No such container: --help")) { try await client.execute(["true"], in: "--help") }
        await #expect(throws: Docker.Error.failed("invalid reference format")) { try await client.image("--help") }
        await #expect(throws: Docker.Error.failed("invalid reference format")) { try await client.pull("--help") }
        await #expect(throws: Docker.Error.self) { try await client.launch(Docker.NewContainer(image: "--help")) }
        await #expect(throws: Docker.Error.self) { try await client.launch(Docker.NewContainer(image: #require(Live.image), name: "--help")) }
    }

    @Test func aNameThatIsTakenLeavesTheOtherContainerAlone() async throws {
        let image = try #require(Live.image)
        try await Live.withContainer { name async throws in
            let before = try await client.container(name)
            await #expect(throws: Docker.Error.nameTaken) { try await client.launch(Docker.NewContainer(image: image, name: name)) }
            #expect(try await client.container(name) == before)
        }
    }

    /// `docker run` leaves the second container behind, and the next try finds its name taken.
    @Test func aContainerWhosePortIsTakenIsRemovedAgain() async throws {
        let image = try #require(Live.image)
        try await Live.withContainer("", { $0.ports = [.init(host: 0, container: 80)] }) { name async throws in
            let port = try #require(await client.container(name).ports.first)
            var second = Docker.NewContainer(image: image, name: Live.name("second"), command: ["sleep", "30"], ports: [port])
            for _ in 1...2 {
                await #expect(throws: Docker.Error.portTaken) { try await client.launch(second) }
                #expect(try await !client.containers(includingStopped: true).contains { $0.name == second.name })
            }
            second.ports = []
            try await client.launch(second)
            try await client.remove(#require(second.name), force: true)
        }
    }

    @Test func aContainerWhoseProgramIsMissingIsRemovedAgain() async throws {
        let container = Docker.NewContainer(image: try #require(Live.image), name: Live.name("broken"), command: ["no-such-program"])
        let error = await #expect(throws: Docker.Error.self) { try await client.launch(container) }
        #expect(error?.message.contains("no-such-program") == true)
        await #expect(throws: Docker.Error.self) { try await client.container(#require(container.name)) }
    }

    @Test func aContainerCanBeRemovedWhenItStops() async throws {
        let name = Live.name("brief")
        let id = try await client.launch(Docker.NewContainer(image: #require(Live.image), name: name, command: ["true"], isRemovedWhenStopped: true))
        #expect(id.count == 64)
        try await Live.wait { try await !client.containers(includingStopped: true).contains { $0.id == id } }
    }

    @Test func otherOptionsGoToDocker() async throws {
        try await Live.withContainer("", { $0.options = ["--hostname", "box", "--health-cmd", "test -f /ok", "--health-interval", "1s", "--health-retries", "1"] }) { name async throws in
            #expect(try await client.execute(["hostname"], in: name).output == Data("box\n".utf8))
            try await Live.wait { try await client.container(name).health == .unhealthy }
            _ = try await client.execute(["touch", "/ok"], in: name)
            try await Live.wait { try await client.container(name).health == .healthy }
        }
    }

    // MARK: Commands in a container

    @Test func aCommandGivesItsExitCodeAndBothOutputs() async throws {
        try await Live.withContainer { name async throws in
            let execution = try await client.execute(["sh", "-c", "echo out; echo err >&2; exit 7"], in: name)
            #expect(execution == Docker.Execution(exitCode: 7, output: Data("out\n".utf8), errors: "err\n"))
            // Arguments arrive as they are: without a shell, and none is an option of docker.
            #expect(try await client.execute(["echo", "$HOME", "--user", "a  b"], in: name).output == Data("$HOME --user a  b\n".utf8))
        }
    }

    @Test func aCommandReadsItsInputByteForByte() async throws {
        // No text, and more than fits into a pipe.
        let input = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 * 31 / 7) })
        try await Live.withContainer { name async throws in
            #expect(try await client.execute(["cat"], in: name, input: input).output == input)
            #expect(try await client.execute(["cat"], in: name) == Docker.Execution(exitCode: 0, output: Data(), errors: ""))
            // A command can end before it has read everything.
            #expect(try await client.execute(["true"], in: name, input: Data(count: 5_000_000)).exitCode == 0)
        }
    }

    @Test func aCommandThatIsMissingThrows() async throws {
        try await Live.withContainer { name async throws in
            let error = await #expect(throws: Docker.Error.self) { try await client.execute(["no-such-program"], in: name) }
            #expect(error?.message.contains("no-such-program") == true)
            let folder = await #expect(throws: Docker.Error.self) { try await client.execute(["/bin"], in: name) }
            #expect(folder?.message.contains("/bin") == true)
            // A shell that doesn't find a program ran: its exit code is the answer.
            #expect(try await client.execute(["sh", "-c", "no-such-program"], in: name).exitCode == 127)
            await #expect(throws: Docker.Error.failed("There is no command to run")) { try await client.execute([], in: name) }
        }
    }

    @Test func aCommandThatTakesTooLongGoesOnInTheContainer() async throws {
        try await Live.withContainer { name async throws in
            let start = ContinuousClock.now
            await #expect(throws: Docker.Error.timedOut) { try await client.execute(["sh", "-c", "sleep 2; touch /done"], in: name, timeout: 1) }
            #expect(ContinuousClock.now - start < .seconds(5))
            try await Live.wait { try await client.execute(["test", "-f", "/done"], in: name).exitCode == 0 }
        }
    }

    // MARK: Logs

    @Test func theLogsAreInTheOrderTheyWereWritten() async throws {
        let script = "for i in 1 2 3; do echo out $i; sleep 0.05; echo err $i >&2; sleep 0.05; done; echo; printf '  no end'"
        let name = Live.name("logs")
        try await client.launch(Docker.NewContainer(image: #require(Live.image), name: name, command: ["sh", "-c", script]))
        try await Live.wait { try await client.container(name).state == .exited }
        let lines = try await client.logs(of: name)
        #expect(lines.map(\.text) == ["out 1", "err 1", "out 2", "err 2", "out 3", "err 3", "", "  no end"])
        #expect(lines.map(\.source) == [.output, .errors, .output, .errors, .output, .errors, .output, .output])
        #expect(zip(lines, lines.dropFirst()).allSatisfy { $0.date <= $1.date })
        #expect(abs(lines[0].date.timeIntervalSinceNow) < 300)
        #expect(try await client.logs(of: name, limit: 3) == lines.suffix(3))
        #expect(try await client.logs(of: name, limit: .max) == lines)
        #expect(try await client.logs(of: name, limit: 0).isEmpty)
        #expect(try await client.logs(of: name, limit: -1).isEmpty)
        try await client.remove(name)
    }

    /// Docker keeps a long line in parts, and writes the time before each one.
    @Test func aLongLineIsOneLine() async throws {
        let name = Live.name("long")
        let script = "yes abcdefg | head -n 20000 | tr -d '\\n' | tee /dev/stderr; echo; echo >&2; echo next"
        try await client.launch(Docker.NewContainer(image: #require(Live.image), name: name, command: ["sh", "-c", script]))
        try await Live.wait { try await client.container(name).state == .exited }
        let long = String(repeating: "abcdefg", count: 20_000)
        let lines = try await client.logs(of: name)
        #expect(lines.count == 3)
        #expect(lines.filter { $0.text == long }.count == 2)
        #expect(lines.contains { $0.text == "next" })
        try await client.remove(name)
    }

    @Test func aTerminalsLinesHaveNoCarriageReturn() async throws {
        let name = Live.name("tty")
        try await client.launch(Docker.NewContainer(image: #require(Live.image), name: name, command: ["sh", "-c", "echo one; echo two >&2"], options: ["--tty"]))
        try await Live.wait { try await client.container(name).state == .exited }
        #expect(try await client.logs(of: name).map(\.text) == ["one", "two"])
        try await client.remove(name)
    }

    // MARK: Any other command

    @Test func aQuestionThatNobodyAnswersIsNoSuccess() async throws {
        await #expect(throws: Docker.Error.needsTerminal) { try await client.run(["container", "prune", "--filter", "label=docker-wrapper=none"]) }
        let printed = try await client.run(["container", "prune", "--force", "--filter", "label=docker-wrapper=none"])
        #expect(String(decoding: printed, as: UTF8.self).contains("Total reclaimed space"))
        let answered = try await client.run(["container", "prune", "--filter", "label=docker-wrapper=none"], input: Data("y\n".utf8))
        #expect(String(decoding: answered, as: UTF8.self).contains("Total reclaimed space"))
    }

    @Test func aCommandThatNeedsATerminalSaysSo() async throws {
        try await Live.withContainer { name async throws in
            await #expect(throws: Docker.Error.needsTerminal) { try await client.run(["container", "exec", "--interactive", "--tty", "--", name, "sh"]) }
        }
        await #expect(throws: Docker.Error.needsTerminal) { try await client.run(["login", "localhost:1"]) }
    }

    @Test func aCancelledCallIsCancelled() async throws {
        try await Live.withContainer { name async throws in
            let start = ContinuousClock.now
            let task = Task { try await client.execute(["sleep", "20"], in: name) }
            try await Task.sleep(for: .milliseconds(500))
            task.cancel()
            await #expect(throws: Docker.Error.cancelled) { try await task.value }
            #expect(ContinuousClock.now - start < .seconds(5))
        }
    }
}

@Suite(.enabled(if: Live.image != nil, "Set DOCKER_WRAPPER_LIVE_IMAGE to an image with a shell, such as busybox"))
struct LiveImagesTests {
    private let client = Live.client

    @Test func anImageIsRead() async throws {
        let image = try await client.image(#require(Live.image))
        #expect(image.id.hasPrefix("sha256:"))
        #expect(!image.tags.isEmpty)
        #expect(image.size > 100_000)
        #expect(image.operatingSystem == "linux")
        #expect(!image.architecture.isEmpty)
        // Only the IDs: another test may give it one more name in the meantime.
        #expect(try await client.images().contains { $0.id == image.id })
        #expect(try await client.image(image.id).id == image.id)
    }

    @Test func anImageCanHaveSeveralNames() async throws {
        let image = try #require(Live.image), first = Live.name("tag") + ":1", second = Live.name("tag") + ":2"
        try await client.tag(image, as: first)
        try await client.tag(first, as: second)
        let id = try await client.image(image).id
        // Listed once, with all its names.
        let listed = try await client.images().filter { $0.id == id }
        #expect(listed.count == 1)
        #expect(Set(listed[0].tags).isSuperset(of: [first, second]))
        try await client.removeImage(first)
        try await client.removeImage(second)
        await #expect(throws: Docker.Error.notFound("No such image: \(first)")) { try await client.image(first) }
        await #expect(throws: Docker.Error.notFound("No such image: \(first)")) { try await client.removeImage(first) }
        await #expect(throws: Docker.Error.notFound("No such image: \(first)")) { try await client.tag(first, as: second) }
        #expect(try await client.image(image).id == id)
    }

    @Test func aFolderIsBuilt() async throws {
        let folder = try TemporaryFolder(), tag = Live.name("build") + ":1", image = try #require(Live.image)
        try folder.write("Dockerfile", "FROM \(image) AS base\nARG WORD=one\nRUN echo $WORD > /word\nCMD [\"cat\", \"/word\"]\nFROM base\nRUN echo last > /word\n")
        let id = try await client.build(at: folder.url, tag: tag)
        let built = try await client.image(tag)
        #expect(built.id == id)
        #expect(built.tags == [tag])
        // Options go to docker as they are, and paths in them start at the folder.
        try folder.write("Other", "FROM \(image)\nCOPY Dockerfile /copy\n")
        let other = try await client.build(at: folder.url, tag: nil, options: ["--file", "Other"])
        #expect(try await client.image(other).tags.isEmpty)
        // One without a name isn't listed.
        #expect(try await !client.images().contains { $0.id == other })
        let base = try await client.build(at: folder.url, tag: tag, options: ["--target", "base", "--build-arg", "WORD=two"])
        #expect(try await client.image(tag).id == base)

        let name = Live.name("built")
        try await client.launch(Docker.NewContainer(image: tag, name: name))
        try await Live.wait { try await client.container(name).state == .exited }
        #expect(try await client.logs(of: name).map(\.text) == ["two"])
        // The container was made from it.
        let error = await #expect(throws: Docker.Error.self) { try await client.removeImage(tag) }
        guard case .inUse = error else { Issue.record("\(String(describing: error))"); return }
        try await client.remove(name)
        try await client.removeImage(tag)
        for id in [id, other] { try? await client.removeImage(id, force: true) }
    }

    @Test func aBuildThatFailsHasTheOutputOfItsSteps() async throws {
        let folder = try TemporaryFolder()
        try folder.write("Dockerfile", "FROM \(try #require(Live.image))\nRUN echo this went wrong; exit 4\n")
        let error = await #expect(throws: Docker.Error.self) { try await client.build(at: folder.url, tag: Live.name("fails")) }
        guard case .failed(let words, let underlying) = error else { Issue.record("\(String(describing: error))"); return }
        #expect(words.contains("exit 4"))
        #expect(try #require(underlying as? Docker.CommandFailure).errors.contains("this went wrong\n"))
        // A folder without a Dockerfile, and one that isn't there.
        let empty = try TemporaryFolder()
        await #expect(throws: Docker.Error.self) { try await client.build(at: empty.url, tag: Live.name("fails")) }
        await #expect(throws: Docker.Error.self) { try await client.build(at: empty.url.appending(path: "gone"), tag: Live.name("fails")) }
    }
}

/// These need a registry of your own that takes images without a login, such as "localhost:5001" after `docker run --detach
/// --publish 127.0.0.1:5001:5000 registry:3`. On a Mac, AirPlay has port 5000.
@Suite(.enabled(if: Live.image != nil && Live.registry != nil, "Set DOCKER_WRAPPER_LIVE_REGISTRY to a registry of your own, such as localhost:5001"))
struct LiveRegistryTests {
    private let client = Live.client

    @Test func anImageGoesToTheRegistryAndComesBack() async throws {
        let name = try #require(Live.registry) + "/" + Live.name("push") + ":1"
        let folder = try TemporaryFolder()
        // One of its own: `pull` finds nothing to do for an image that is here under another name.
        try folder.write("Dockerfile", "FROM \(try #require(Live.image))\nLABEL name=\(name)\n")
        let id = try await client.build(at: folder.url, tag: name)
        try await client.push(name)
        try await client.removeImage(name)
        await #expect(throws: Docker.Error.self) { try await client.image(name) }
        try await client.pull(name)
        #expect(try await client.image(name).id == id)
        try await client.removeImage(name)
        // `launch` pulls it too.
        let container = Live.name("pulled")
        try await client.launch(Docker.NewContainer(image: name, name: container, command: ["true"]))
        try await client.remove(container, force: true)
        try await client.removeImage(name)
    }

    @Test func anImageThatTheRegistryDoesntHaveIsNotFound() async throws {
        let name = try #require(Live.registry) + "/" + Live.name("none") + ":1"
        func isNotFound(_ error: Docker.Error?) -> Bool { if case .notFound = error { true } else { false } }
        #expect(isNotFound(await #expect(throws: Docker.Error.self) { try await client.pull(name) }))
        #expect(isNotFound(await #expect(throws: Docker.Error.self) { try await client.push(name) }))
        #expect(isNotFound(await #expect(throws: Docker.Error.self) { try await client.launch(Docker.NewContainer(image: name)) }))
    }
}

extension Live {
    static let registry = ProcessInfo.processInfo.environment["DOCKER_WRAPPER_LIVE_REGISTRY"]
}

import Foundation
import Testing
@testable import DockerClient

@Suite struct ErrorTests {
    @Test func eachErrorHasWordsForPeople() {
        #expect(Docker.Error.dockerMissing.message == "Docker is not installed")
        #expect(Docker.Error.engineNotRunning.message == "Docker is not running")
        #expect(Docker.Error.notFound("No such container: web").message == "No such container: web")
        #expect(Docker.Error.containerNotRunning.message == "The container is not running")
        #expect(Docker.Error.nameTaken.message == "Another container already has this name")
        #expect(Docker.Error.portTaken.message == "Another container or program already uses this port")
        #expect(Docker.Error.inUse("volume is in use").message == "volume is in use")
        #expect(Docker.Error.authenticationFailed.message == "The registry refused the login, or has no such image")
        #expect(Docker.Error.needsTerminal.message == "docker needed a terminal to ask a question")
        #expect(Docker.Error.timedOut.message == "docker took too long")
        #expect(Docker.Error.notSupported("rename(_:)").message == "rename(_:) is not supported")
        #expect(Docker.Error.cancelled.message == "Cancelled")
        #expect(Docker.Error.failed("invalid reference format").message == "invalid reference format")
    }

    @Test func errorsCompareByCaseAndWordsButNotByTheErrorUnderneath() {
        #expect(Docker.Error.failed("x", underlying: Docker.CommandFailure(exitCode: 1, errors: "x")) == .failed("x"))
        #expect(Docker.Error.failed("x") != .failed("y"))
        #expect(Docker.Error.failed("x") != .notFound("x"))
        #expect(Docker.Error.notFound("x") == .notFound("x"))
        #expect(Docker.Error.nameTaken == .nameTaken)
        #expect(Docker.Error.nameTaken != .portTaken)
    }

    /// Recorded from Docker 24.0, 27.5, 28.2 and 29.10, with shorter IDs. A line without a version is the same in all of
    /// them.
    @Test(arguments: [
        // No engine
        ("Cannot connect to the Docker daemon at unix:///nope.sock. Is the docker daemon running?\n", Docker.Error.engineNotRunning),   // to 28
        ("failed to connect to the docker API at unix:///nope.sock; check if the path is correct and if the daemon is running: dial unix /nope.sock: connect: no such file or directory\n", .engineNotRunning),   // 29
        ("ERROR: failed to connect to the docker API at unix:///nope.sock; check if the path is correct and if the daemon is running: dial unix /nope.sock: connect: no such file or directory\n", .engineNotRunning),   // a build
        // Docker Desktop while its engine starts: not recorded, but from https://github.com/docker/for-mac/issues/7775
        ("request returned 500 Internal Server Error for API route and version http://%2FUsers%2Fann%2F.docker%2Frun%2Fdocker.sock/v1.51/version, check if the server supports the requested API version\n", .engineNotRunning),
        // Not found
        ("Error response from daemon: No such container: web\n", .notFound("No such container: web")),
        ("Error response from daemon: No such container: web\nError: failed to start containers: web\n", .notFound("No such container: web")),   // to 28
        ("Error response from daemon: No such container: web\nfailed to start containers: web\n", .notFound("No such container: web")),   // 29
        ("Error response from daemon: No such image: nope:latest\n", .notFound("No such image: nope:latest")),
        ("Error response from daemon: get nope: no such volume\n", .notFound("get nope: no such volume")),
        ("Error response from daemon: network nope not found\nexit status 1\n", .notFound("network nope not found")),
        ("docker: Error response from daemon: network nope not found.\nSee 'docker run --help'.\n", .notFound("network nope not found.")),   // 24, 27
        ("Error response from daemon: manifest for localhost:5000/lab/nope:latest not found: manifest unknown: manifest unknown\n",   // to 28
         .notFound("manifest for localhost:5000/lab/nope:latest not found: manifest unknown: manifest unknown")),
        ("Error response from daemon: failed to resolve reference \"localhost:5000/lab/nope:latest\": localhost:5000/lab/nope:latest: not found\n",   // 29
         .notFound("failed to resolve reference \"localhost:5000/lab/nope:latest\": localhost:5000/lab/nope:latest: not found")),
        ("An image does not exist locally with the tag: localhost:5000/lab/nothere\n", .notFound("An image does not exist locally with the tag: localhost:5000/lab/nothere")),   // to 28
        ("tag does not exist: localhost:5000/lab/nothere:1\n", .notFound("tag does not exist: localhost:5000/lab/nothere:1")),   // 29
        // Taken
        ("Error response from daemon: Conflict. The container name \"/web\" is already in use by container \"c27231f4\". You have to remove (or rename) that container to be able to reuse that name.\n", .nameTaken),
        ("Error response from daemon: driver failed programming external connectivity on endpoint web2 (71d1): Bind for 0.0.0.0:8080 failed: port is already allocated\nError: failed to start containers: web2\n", .portTaken),
        ("Error response from daemon: driver failed programming external connectivity on endpoint web2 (03e1): Error starting userland proxy: listen tcp4 127.0.0.1:8099: bind: address already in use\nError: failed to start containers: web2\n", .portTaken),   // 24
        ("Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint web2 (03e1): failed to bind host port 127.0.0.1:8099/tcp: address already in use\nfailed to start containers: web2\n", .portTaken),   // 29
        // Docker Desktop, when another program of the Mac has the port: not recorded, but from https://forums.docker.com/t/138807
        ("Error response from daemon: Ports are not available: exposing port TCP 0.0.0.0:5900 -> 0.0.0.0:0: listen tcp 0.0.0.0:5900: bind: address already in use\n", .portTaken),
        // In use
        ("Error response from daemon: You cannot remove a running container 8a0a. Stop the container before attempting removal or force remove\n",   // 24
         .inUse("You cannot remove a running container 8a0a. Stop the container before attempting removal or force remove")),
        ("Error response from daemon: cannot remove container \"web\": container is running: stop the container before removing or force remove\n",   // 28, 29
         .inUse("cannot remove container \"web\": container is running: stop the container before removing or force remove")),
        ("Error response from daemon: cannot remove container \"web\": container is paused and must be unpaused first\n",
         .inUse("cannot remove container \"web\": container is paused and must be unpaused first")),
        ("Error response from daemon: conflict: unable to delete busybox:test (must be forced) - container c272 is using its referenced image 76f7\n",   // 29
         .inUse("conflict: unable to delete busybox:test (must be forced) - container c272 is using its referenced image 76f7")),
        ("Error response from daemon: remove data: volume is in use - [af87]\n", .inUse("remove data: volume is in use - [af87]")),
        ("Error response from daemon: error while removing network: network labn has active endpoints (name:\"web\" id:\"f4ea\")\nexit status 1\n",   // 29
         .inUse("error while removing network: network labn has active endpoints (name:\"web\" id:\"f4ea\")")),
        // Not running
        ("Error response from daemon: Container d239 is not running\n", .containerNotRunning),   // 24
        ("Error response from daemon: container d239 is not running\n", .containerNotRunning),   // from 27
        // The registry wants a login, or another one
        ("Error response from daemon: Head \"http://localhost:5001/v2/lab/busybox/manifests/1\": no basic auth credentials\n", .authenticationFailed),   // to 28
        ("Error response from daemon: failed to resolve reference \"localhost:5001/lab/busybox:1\": pull access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials\n", .authenticationFailed),   // 29
        ("no basic auth credentials\n", .authenticationFailed),   // push, to 28
        ("push access denied, repository does not exist or may require authorization: authorization failed: no basic auth credentials\n", .authenticationFailed),   // 29
        ("Error response from daemon: unauthorized: authentication required\n", .authenticationFailed),   // 24, 27
        ("Error response from daemon: unknown: failed to resolve reference \"localhost:5001/lab/busybox:1\": unexpected status from HEAD request to http://localhost:5001/v2/lab/busybox/manifests/1: 401 Unauthorized\n", .authenticationFailed),   // 29
        // Questions
        ("the input device is not a TTY\n", .needsTerminal),   // to 28
        ("cannot attach stdin to a TTY-enabled container because stdin is not a terminal\n", .needsTerminal),   // 29
        ("Error: Cannot perform an interactive login from a non TTY device\n", .needsTerminal),   // to 28
        ("error: cannot perform an interactive login from a non-TTY device\n", .needsTerminal),   // 29
    ])
    func eachFailureBecomesItsError(errors: String, expected: Docker.Error) {
        #expect(DockerCommandLine.error(for: .failed(errors)) == expected)
    }

    /// `docker run` has more around the same words.
    @Test func theWordsOfDockerRunAreFoundToo() {
        let errors = "Unable to find image 'busybox:test' locally\ndocker: Error response from daemon: Conflict. The container name \"/web\" is already in use by container \"c272\".\n\nRun 'docker run --help' for more information\n"
        #expect(DockerCommandLine.error(for: .failed(errors, exitCode: 125)) == .nameTaken)
    }

    /// What a step of a build prints can be any text, and so can its command.
    @Test(arguments: [
        """
        #6 [2/2] RUN npm install; echo unauthorized: x
        #6 1.204 npm error 401 Unauthorized - GET https://npm.example.com/left-pad
        #6 ERROR: process "/bin/sh -c npm install; echo unauthorized: x" did not complete successfully: exit code: 1
        ------
        1.204 npm error 401 Unauthorized - GET https://npm.example.com/left-pad
        ------
        ERROR: failed to build: failed to solve: process "/bin/sh -c npm install; echo unauthorized: x" did not complete successfully: exit code: 1

        """,
        """
        Step 2/2 : RUN npm install; echo unauthorized: x
        Error: listen: address already in use
        The command '/bin/sh -c npm install; echo unauthorized: x' returned a non-zero code: 1

        """,
    ])
    func aStepOfABuildThatFailedIsNoOtherFailure(log: String) throws {
        let error = DockerCommandLine.error(for: .failed(log))
        guard case .failed(let words, let underlying) = error else { Issue.record("\(error)"); return }
        #expect(words.contains("npm install"))
        #expect(try #require(underlying as? Docker.CommandFailure).errors == log)
    }

    /// Of everything else, the line that says what went wrong.
    @Test(arguments: [
        ("invalid reference format\n", "invalid reference format"),
        ("unknown flag: --nope\n\nUsage:  docker container ls [OPTIONS]\n\nRun 'docker container ls --help' for more information\n", "unknown flag: --nope"),
        ("unknown flag: --nope\nSee 'docker container ls --help'.\n", "unknown flag: --nope"),
        ("docker: unknown command: docker nope\n\nRun 'docker --help' for more information\n", "unknown command: docker nope"),
        ("docker: 'nope' is not a docker command.\nSee 'docker --help'\n", "'nope' is not a docker command."),
        ("WARNING: something else\nno configuration file provided: not found\n", "no configuration file provided: not found"),
        ("#6 ERROR: exit code: 4\n------\n > [3/3] RUN exit 4:\n0.098 this went wrong\n------\nERROR: failed to build: failed to solve: exit code: 4\n", "failed to build: failed to solve: exit code: 4"),
        ("ERROR: failed to build: failed to solve: localhost:5000/nobase:1: failed to resolve source metadata: localhost:5000/nobase:1: not found\n",
         "failed to build: failed to solve: localhost:5000/nobase:1: failed to resolve source metadata: localhost:5000/nobase:1: not found"),
        ("DEPRECATED: The legacy builder is deprecated.\n\u{1B}[91mthis went wrong\n\u{1B}[0mThe command '/bin/sh -c exit 4' returned a non-zero code: 4\n", "The command '/bin/sh -c exit 4' returned a non-zero code: 4"),
        ("error during connect: Get \"http://docker.example.com/v1.57/containers/json\": command [ssh -l ann -T -- box docker system dial-stdio] has exited with exit status 255, make sure the URL is valid, and Docker 18.09 or later is installed on the remote host: stderr=Host key verification failed.\r\n\n",
         "error during connect: Get \"http://docker.example.com/v1.57/containers/json\": command [ssh -l ann -T -- box docker system dial-stdio] has exited with exit status 255, make sure the URL is valid, and Docker 18.09 or later is installed on the remote host: stderr=Host key verification failed."),
        ("", "docker exited with code 3"),
    ])
    func anotherFailureHasDockersWords(errors: String, words: String) throws {
        let error = DockerCommandLine.error(for: .failed(errors, exitCode: 3))
        #expect(error == .failed(words))
        guard case .failed(_, let underlying) = error else { return }
        #expect(underlying as? Docker.CommandFailure == Docker.CommandFailure(exitCode: 3, errors: errors))
    }

    @Test(arguments: [(CommandError.timedOut as any Error, Docker.Error.timedOut), (CancellationError(), .cancelled)])
    func aTimeoutOrACancelledTaskBecomesItsError(thrown: any Error, expected: Docker.Error) async {
        let runner = StubRunner()
        runner.answer = { throw thrown }
        await #expect(throws: expected) { try await runner.client.containers() }
    }

    @Test func anAnswerThatIsNoJSONHasTheErrorUnderneath() async throws {
        let runner = StubRunner()
        runner.answer = { .printed("no JSON") }
        let error = await #expect(throws: Docker.Error.self) { try await runner.client.engine() }
        #expect(error == .failed("docker's answer can't be read"))
        guard case .failed(_, let underlying) = error else { return }
        #expect(underlying is DecodingError)
    }
}

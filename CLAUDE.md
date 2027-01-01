# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

Use Xcode's toolchain for every build and test. With the Command Line Tools alone, the test target may not compile, because SwiftPM doesn't find the macros of Swift Testing there. That failure is not a code bug.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --build-tests                              # everything, tests included
swift test                                             # all tests that need no Docker
swift test --filter LogsTests                          # one suite
DOCKER_WRAPPER_LIVE_IMAGE=busybox swift test           # the live tests too, against the Docker of this Mac
```

## Architecture

A Swift package for macOS 14+, in Swift 6 language mode: every public type is `Sendable`, and every call uses typed throws. It has one product, target and module: `DockerClient`. It is built like git-wrapper, so that an app can use both. No target here can be named `GitClient`, `GitWrapper`, `GHWrapper` or `CommandRunning`: SwiftPM refuses an app whose packages have two targets of one name.

- **`Docker`** (`Docker.swift`): the public API. `Docker.client(settings:)` gives `any Docker.Client`, the protocol with all the calls. The models are `Docker.Container`, `Docker.Image`, `Docker.Engine`, `Docker.LogLine` and `Docker.Execution`, what `launch` takes is a `Docker.NewContainer`, and each failure is a `Docker.Error`.
- **`DockerCommandLine`:** the client, internal. It runs `docker …` through a `CommandRunner`.
- **`CommandRunner` and `ProcessRunner`:** start a command with swift-subprocess, which gives input, timeouts and cancellation. They come from git-wrapper, plus the folder that a command starts in. Tests put a stub in their place.
- **`DockerLocator`:** finds docker, and makes the `PATH` that docker gets. It looks at the disk only.

### What the code relies on

- **Lists** come in two steps: `ls --quiet` gives the IDs, and `inspect` all the rest, as JSON. The columns of `ls` are for people: a label with a comma looks like two labels, and sizes are rounded. `inspect` fails when one of the IDs is gone, but still prints the others, so "No such container" is no failure there.
- **`launch`** is `container create` and `container start`, not `docker run`, which leaves a container that it couldn't start. The clean-up runs in a task of its own: the task of the call can be cancelled. It removes by ID, never by name.
- **`execute`:** docker gives the exit code of the command as its own. `errorBeforeExecution(of:)` tells the two apart by docker's words. docker writes "OCI runtime exec failed" to standard output.
- **Logs:** with `--timestamps`, each output has the times to merge them. Docker keeps lines of more than 16 KB in parts and writes the time of the line before each part. The code works with bytes, because a part can end inside a character.
- **`build`** takes the ID from `--iidfile`. With `--quiet`, docker leaves out why a step failed. The older builder, which docker uses without buildx, writes the output of the steps to standard output.
- **Failures:** `DockerCommandLine.error(for:)` recognizes them by docker's English words, in the one line that says what went wrong. The other lines can be any text, such as the output of a build. `ErrorTests` has the words of Docker 24, 27, 28 and 29: add to them, don't replace them.
- **Questions:** without an answer, `docker container prune` does nothing and exits with 0. `run` looks at the end of the output for that.
- **Names from outside** go after `--`, or in one argument with their option (`--name=…`).
- **`PATH`:** an app from the Finder has the system's folders only. docker needs the others too, to start `docker-credential-desktop` and the like by name.
- **Input** goes through a file without a name, never through a pipe: when docker ends before it has read everything, writing to a pipe ends the app (SIGPIPE).

### The terminal

`usesTerminal` is off by default in `Docker.Settings` and `ProcessRunner`. Off: each command starts in a session of its own, without a terminal, and a cancel or a timeout signals the whole process group. On: ssh may ask in the app's terminal. `docker run -it` works in neither: its output is a pipe.

### To grow the API

- A method added to `Docker.Client` gets a default in a protocol extension that throws `.notSupported("<method>")`, so apps' fakes keep compiling.
- Short forms (100 lines, no force) are extension methods with fewer parameters. One with the requirement's full signature would become its default implementation, and call itself.
- A new error case needs its `message`, and an arm in `parts`, which `==` compares.
- A new limit, such as a timeout, is a field of `Docker.Settings` with today's value as its default, not a `static let`. For a time limit, its `didSet` and the `init` apply `asTimeLimit`, so it is at least 1 second.

## Rules

- The package is for any app: it doesn't know or name one.
- The package never reads or stores a login: docker keeps them.
- Never build a command from a string or run it through a shell: arguments go to `docker` one by one.
- No singletons: no `static let shared`, `live` or `default` instance of a client or runner. Callers build `Docker.client()` and pass it in. Plain constants are fine.
- Keep `README.md` in step with changes to public behavior.
- Doc comments and the README use short, plain sentences that say what a thing does and why. Write new ones the same way.

## Tests

Swift Testing (`@Suite`, `@Test`, `#expect`), not XCTest.

- **`StubRunner`** answers in docker's place, with what a real docker printed. These tests need neither Docker nor the network.
- **`TemporaryFolder`** can hold a script in docker's place, for what counts in a real process: the environment, the folder, a cancelled call.
- **`InputTests`** are exit tests (`#expect(processExitsWith: .success)`), for open files and signals.
- **`LiveTests`** run only when `DOCKER_WRAPPER_LIVE_IMAGE` names an image, and `LiveRegistryTests` only with `DOCKER_WRAPPER_LIVE_REGISTRY` too. They give everything they make a name from `Live.name`, remove it again, and leave the person's own containers alone. Never add one that prunes without a filter.
- In a closure whose only `try`s are inside `#expect`, write `async throws` out. Some compilers don't notice otherwise that it can throw.

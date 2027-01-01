# docker-wrapper

A Swift package that runs `docker` for Mac apps. `Docker.client()` has typed calls for containers and images: list them, launch, start, stop and remove containers, run commands in them, read their logs, and pull, build, tag and push images. `run` takes any other docker command, such as `docker compose`. It is for any engine that the docker command reaches: Docker Desktop, OrbStack, Colima, or one on another computer. Logins stay with docker.

It is built like [git-wrapper](https://github.com/rexcosta/git-wrapper), and an app can use both.

## Requirements

- macOS 14 or later
- Swift 6.2 or later
- Docker 24 or later

## What it does

A container or an image is given by its name or its ID.

- **Containers:** `containers` gives the ones that run, and with `includingStopped: true` all of them. Each has its name, image, command, state, health, exit code, times, open ports and labels. `container` gives one. `start`, `stop`, `restart` and `remove` do what they say. A container that runs is only removed with `force: true`, and volumes always stay.
- **Launch:** `launch` makes a container from an image and starts it, like `docker run --detach`, and pulls the image first if it isn't there. When the container can't be started, such as when its port is taken, it is removed again. `docker run` would leave it, and the next try would find its name taken.
- **Ports** of a launched container are open on this Mac only, unless you pass an `address:`. docker itself opens them to the whole network.
- **Commands in a container:** `execute` gives the command's exit code and both of its outputs. Only a command that couldn't be started throws. A call that is cancelled or takes too long stops waiting, but the command goes on in the container.
- **Logs:** `logs` gives the newest 100 lines, each with its time, and whether it came from standard output or standard error. docker gives the two apart, and the package puts them back in order. Pass `limit:` for more: `Int.max` reads every one.
- **Images:** `images` gives the ones that have a name, the newest first, and `image` gives one. `pull`, `push`, `tag` and `removeImage` take a name. `push` sends an image to the registry in its name.
- **Builds:** `build` builds the Dockerfile of a folder and gives the ID of the image. When a step fails, the error underneath has the output of the steps (see "Errors").
- **Any other command:** `run` gives what docker printed, as `Data`. A command can get input, a time limit and a folder of its own. It answers when docker has finished, so it is not for commands that never do, such as `docker logs --follow`.
- **No silent no:** `docker container prune` asks whether it may. When nobody can answer, docker does nothing and says that all went well. `run` throws `.needsTerminal` then. Pass `--force`.
- **Names stay names:** a name goes after `--`, or into one argument with its option, so text from outside your app is never an option. The arguments of `run`, and the `options` of a container or a build, go to docker as they are.
- **Time:** by default, 30 seconds for quick commands (`timeout`), and 10 minutes (`longTimeout`) for `launch`, `pull`, `push` and `build`, which may move large images, and for `stop` and `restart`, which wait for the container. See "Settings".
- **Finding docker:** an app started from the Finder doesn't get the shell's `PATH`, so the package also looks where Docker Desktop, OrbStack, Rancher Desktop, Homebrew and MacPorts put docker. docker gets these folders in its own `PATH` too. It needs them to find the program that keeps the logins, such as `docker-credential-desktop`: without that one, Docker 29 can't even pull a public image. `isInstalled` says whether there is a docker, and `engine` whether an engine answers.

### Errors

Every call throws a `Docker.Error`, as a typed throw, so `catch` gets a `Docker.Error`. Its `message` has words an app can show.

- `dockerMissing` and `engineNotRunning`: Docker isn't installed, or isn't started.
- `notFound`: there is no such container, image, volume or network. `containerNotRunning`: it has to run for this.
- `nameTaken` and `portTaken`: another container has the name, or another container or program has the port.
- `inUse`: something still needs it, such as a container that was made from the image.
- `authenticationFailed`: the registry refused the login, or there is none. Registries often say the same of an image that doesn't exist.
- `needsTerminal`, `timedOut` and `cancelled`.
- `failed`: anything else, with docker's own words. The error underneath is a `Docker.CommandFailure` with the exit code and all that docker wrote, such as the output of a build.

### The terminal

By default, docker starts without your app's terminal, so nothing waits for a person. A call that is cancelled or times out also stops what docker started, such as ssh or compose.

A command-line tool can turn on `usesTerminal` in the settings to share its terminal instead. For an engine on another computer, ssh may then ask there for a passphrase, and the call waits for the answer, up to its time limit. Ctrl-C in that terminal stops docker too; a cancelled call stops only docker itself.

A command that wants a terminal of its own, such as `docker run -it`, throws `.needsTerminal` either way: the package reads what it prints.

### Settings

`Docker.client(settings:)` takes the choices and limits of the client. Start from `.defaults` and change only what you need:

```swift
var settings = Docker.Settings.defaults
settings.context = "orbstack"
settings.longTimeout = 30 * 60
let docker = Docker.client(settings: settings)
```

- **`usesTerminal`:** off.
- **`timeout`:** 30 seconds, for quick commands. `run` and `execute` also take a `timeout:` for one call.
- **`longTimeout`:** 10 minutes, for `launch`, `pull`, `push`, `build`, `stop` and `restart`.
- **`context`:** nil, for the engine that the person uses. Otherwise the name of a docker context: `docker context ls` lists them.
- **`executable`:** nil, for the docker that is found on this Mac. With another one, such as a docker inside your app, only that one counts.
- **`environment`:** nil, for your app's own environment. Otherwise it is all that docker gets, besides what the package sets itself: `DOCKER_CLI_HINTS` and `DOCKER_CLI_HOOKS` are off, and `PATH` gets the folders of "Finding docker" at its end.
- Times are in seconds. A time under 1 second, or NaN, becomes 1 second, and `.infinity` means no limit.

## Example

```swift
import DockerClient
import Foundation

let docker = Docker.client()
do {
    for container in try await docker.containers(includingStopped: true) {
        print(container.name, container.image, container.state, container.ports.map(\.host))
    }

    // A database for this Mac only. Its files stay in the volume when the container goes.
    try await docker.launch(Docker.NewContainer(
        image: "postgres:17",
        name: "shop-db",
        environment: ["POSTGRES_PASSWORD": "only-for-tests"],
        ports: [.init(host: 5432, container: 5432)],
        mounts: [.init(.volume("shop-data"), at: "/var/lib/postgresql/data")]
    ))
    // It has started, but it may not be ready yet.
    while try await docker.execute(["pg_isready"], in: "shop-db").exitCode != 0 {
        try? await Task.sleep(for: .seconds(1))
    }
    for line in try await docker.logs(of: "shop-db", limit: 20) {
        print(line.date.formatted(), line.text)
    }
} catch .engineNotRunning {
    print("Start Docker first.")
} catch {
    // `error` is a Docker.Error.
    print(error.message)
}
```

A build that fails says why:

```swift
do {
    try await docker.build(at: URL(filePath: "/path/to/shop"), tag: "shop:1")
} catch {
    print(error.message)
    if case .failed(_, let underlying as Docker.CommandFailure) = error { print(underlying.errors) }
}
```

For anything the typed calls don't cover, use `run`:

```swift
// Docker Compose, in the folder of its file. It may pull images, so it gets more time.
_ = try await docker.run(["compose", "up", "--detach"], timeout: 600, at: folder)

// Its containers, by service.
for container in try await docker.containers() where container.labels["com.docker.compose.project"] == "shop" {
    print(container.labels["com.docker.compose.service"] ?? "", container.state)
}

// A login, with the token as input: other programs can read the arguments of a command.
_ = try await docker.run(["login", "ghcr.io", "--username", "ann", "--password-stdin"], input: Data(token.utf8))
```

## Testing your own code

Pass your code an `any Docker.Client`, and in its tests pass a fake that conforms to that protocol. The models have public initializers, so a fake can make them:

```swift
struct FakeDocker: Docker.Client {
    var containers: [Docker.Container]

    func containers(includingStopped: Bool) async throws(Docker.Error) -> [Docker.Container] {
        containers
    }

    // …and the protocol's other methods.
}
```

A method added to the protocol later will come with a default that throws `Docker.Error.notSupported`, so your fakes keep compiling.

## Use it in a project

Add the package to your `Package.swift`:

```swift
dependencies: [.package(url: "https://github.com/rexcosta/docker-wrapper", branch: "main")],
targets: [
    .target(name: "YourTarget", dependencies: [.product(name: "DockerClient", package: "docker-wrapper")]),
]
```

The package has no tagged version yet, so this follows `main`. When a version is tagged, use `from: "<version>"` in place of `branch: "main"`.

In an Xcode project, use **File > Add Package Dependencies…** and enter the same address.

## Tests

```sh
swift test
```

If `swift test` says it requires Xcode, put `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in front of it. These tests need neither Docker nor the network.

The live tests run against your own Docker, and only when you name an image with a shell for them:

```sh
docker pull busybox
DOCKER_WRAPPER_LIVE_IMAGE=busybox swift test
```

They make containers, images and volumes whose names start with `docker-wrapper-`, and remove them again. With a registry of your own, they also push and pull:

```sh
docker run --detach --publish 127.0.0.1:5001:5000 --name registry registry:3
DOCKER_WRAPPER_LIVE_IMAGE=busybox DOCKER_WRAPPER_LIVE_REGISTRY=localhost:5001 swift test
```

The recorded answers in the tests are from Docker 24.0, 27.5, 28.2 and 29.10.

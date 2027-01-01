import Foundation
import Testing
@testable import DockerClient

@Suite struct ContainersTests {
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

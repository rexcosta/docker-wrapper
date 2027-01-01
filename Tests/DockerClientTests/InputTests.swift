import Foundation
import Testing
@testable import DockerClient

/// Each test in a process of its own, for what counts in the whole process: signals and open files. Everyday programs
/// stand in for docker.
@Suite struct InputTests {
    /// Input through a pipe ended the app here (SIGPIPE).
    @Test func dockerMayLeaveItsInputUnread() async {
        await #expect(processExitsWith: .success) {
            signal(SIGPIPE, SIG_DFL)  // As in an app: `swift test` ignores it.
            let client = Docker.client(settings: Docker.Settings(executable: URL(filePath: "/usr/bin/true")))
            // Many times: now and then, a pipe goes well.
            for _ in 0..<20 {
                let printed = try await client.run([], input: Data(count: 5_000_000))
                #expect(printed.isEmpty)
            }
        }
    }

    @Test func callsLeaveNoFileOpen() async {
        await #expect(processExitsWith: .success) {
            let client = Docker.client(settings: Docker.Settings(executable: URL(filePath: "/bin/cat")))
            try await expectNoFileLeftOpen(by: client) {
                for number in 0..<100 {
                    let input = number.isMultiple(of: 2) ? Data() : Data("x".utf8)
                    let printed = try await client.run([], input: input)
                    #expect(printed == input)
                }
            }
        }
    }

    @Test func aDockerThatCantBeStartedLeavesNoFileOpen() async {
        await #expect(processExitsWith: .success) {
            let folder = try TemporaryFolder()
            let broken = Docker.client(settings: Docker.Settings(executable: try folder.writeProgram("docker", "This is no program.")))
            try await expectNoFileLeftOpen(by: Docker.client(settings: Docker.Settings(executable: URL(filePath: "/bin/cat")))) {
                for number in 0..<100 {
                    let input = number.isMultiple(of: 2) ? Data() : Data("x".utf8)
                    await #expect(throws: Docker.Error.self) { try await broken.run([], input: input) }
                }
            }
        }
    }
}

/// Counts the open files before and after `calls`.
private func expectNoFileLeftOpen(by client: any Docker.Client, after calls: () async throws -> Void) async throws {
    func openFiles() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count }
    // The first call opens what swift-subprocess keeps for all of them.
    _ = try await client.run([], input: Data("x".utf8))
    let before = try openFiles()
    try await calls()
    #expect(try openFiles() == before)
}

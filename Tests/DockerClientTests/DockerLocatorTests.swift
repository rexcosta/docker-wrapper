import Foundation
import Testing
@testable import DockerClient

/// No test needs a certain docker on this Mac: each says what is there.
@Suite struct DockerLocatorTests {
    private func find(chosen: String? = nil, path: String = "/usr/bin:/bin", _ installed: Set<String>) -> String? {
        DockerLocator.find(chosen: chosen, path: path, home: "/Users/ann", isProgram: installed.contains)
    }

    @Test func thePathWins() {
        #expect(find(path: "/custom/bin:/usr/bin", ["/usr/local/bin/docker", "/custom/bin/docker"]) == "/custom/bin/docker")
        #expect(find(path: "/custom/bin:/usr/bin", ["/usr/local/bin/docker"]) == "/usr/local/bin/docker")
    }

    /// What an app that was started from the Finder has to look for.
    @Test(arguments: [
        "/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/opt/local/bin/docker", "/Users/ann/.docker/bin/docker",
        "/Users/ann/.orbstack/bin/docker", "/Users/ann/.rd/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker",
    ])
    func dockerIsFoundWithoutTheShellsPath(docker: String) {
        #expect(find([docker]) == docker)
        #expect(find(path: "", [docker]) == docker)
    }

    @Test func aMacWithoutDockerHasNone() {
        #expect(find([]) == nil)
    }

    @Test func aChosenDockerIsTheOnlyOneThatCounts() {
        #expect(find(chosen: "/mine/docker", ["/mine/docker", "/usr/local/bin/docker"]) == "/mine/docker")
        #expect(find(chosen: "/gone/docker", ["/usr/local/bin/docker"]) == nil)
    }

    /// docker starts the program that keeps the logins by its name, and it is in one of these folders.
    @Test func dockerSearchesTheUsualFoldersAfterThoseOfThePath() {
        let usual = "/usr/local/bin:/opt/homebrew/bin:/opt/local/bin:/Users/ann/.docker/bin:/Users/ann/.orbstack/bin:/Users/ann/.rd/bin:/Applications/Docker.app/Contents/Resources/bin"
        #expect(DockerLocator.searchPath("/usr/bin:/bin", chosen: nil, home: "/Users/ann") == "/usr/bin:/bin:" + usual)
        #expect(DockerLocator.searchPath(nil, chosen: nil, home: "/Users/ann") == usual)
        // One that is there already keeps its place.
        #expect(DockerLocator.searchPath("/opt/homebrew/bin:/usr/bin", chosen: nil, home: "/Users/ann") == "/opt/homebrew/bin:/usr/bin:" + usual.replacing("/opt/homebrew/bin:", with: ""))
    }

    @Test func dockerSearchesItsOwnFolderToo() {
        let path = DockerLocator.searchPath("/usr/bin", chosen: URL(filePath: "/Applications/My App.app/Contents/Helpers/docker"), home: "/Users/ann")
        #expect(path.hasPrefix("/usr/bin:/Applications/My App.app/Contents/Helpers:/usr/local/bin:"))
    }
}

import Foundation

/// Where docker is on this Mac. It looks at the disk only, and starts nothing.
enum DockerLocator {
    /// With `chosen`, that docker is the only one that counts.
    static func find(chosen: URL?) -> String? {
        find(
            chosen: chosen?.path(percentEncoded: false), path: ProcessInfo.processInfo.environment["PATH"] ?? "",
            home: NSHomeDirectory(), isProgram: isProgram
        )
    }

    static func find(chosen: String? = nil, path: String, home: String, isProgram: (String) -> Bool) -> String? {
        let folders = path.split(separator: ":").map(String.init) + usualFolders(home: home)
        return (chosen.map { [$0] } ?? folders.map { "\($0)/docker" }).first(where: isProgram)
    }

    /// The PATH that docker gets: `path`, and after it the folder of the chosen docker and the usual ones.
    ///
    /// docker starts other programs by their name, such as the one that keeps the logins (docker-credential-desktop or
    /// docker-credential-osxkeychain). Without it, docker has no logins, and Docker 29 can't even pull a public image.
    static func searchPath(_ path: String?, chosen: URL?, home: String = NSHomeDirectory()) -> String {
        let folders = (path ?? "").split(separator: ":").map(String.init)
        let own = chosen.map { [($0.path(percentEncoded: false) as NSString).deletingLastPathComponent] } ?? []
        let added = (own + usualFolders(home: home)).filter { !folders.contains($0) }
        return (folders + added).joined(separator: ":")
    }

    /// Where docker and its programs can be. An app started from the Finder doesn't get the shell's PATH, so it wouldn't
    /// find any of them.
    private static func usualFolders(home: String) -> [String] {
        [
            "/usr/local/bin", "/opt/homebrew/bin", "/opt/local/bin",   // Docker Desktop or OrbStack, Homebrew, MacPorts
            "\(home)/.docker/bin", "\(home)/.orbstack/bin", "\(home)/.rd/bin",   // the same two, and Rancher Desktop
            "/Applications/Docker.app/Contents/Resources/bin",
        ]
    }

    /// Whether it can be run. A folder counts as executable too.
    private static func isProgram(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
}

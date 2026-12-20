import Foundation

/// Which of the apps on this Mac a Homebrew cask installed. Reads only.
enum CaskApps {
    /// The apps among `apps` that are `package`'s, and whether that's all there is to know about it:
    /// - the .app bundles it names, at the path brew gives, or else (`byName`) the first one with that folder name;
    /// - what brew puts in place or deletes with it (`BrewPackage.places`): that very app, or one in that folder;
    /// - what its .pkg receipts installed.
    /// Never through its `quit` or `signal`: those can name another maker's app.
    /// Not `complete` when it has an installer of its own and neither an app nor a receipt of it can be found:
    /// one of the apps may then be its app without taydic knowing which.
    static func find(_ package: BrewPackage, among apps: [App], byName: Bool, home: String,
                     pkgutil: ([String]) -> String) -> (apps: [App], complete: Bool) {
        guard package.kind == .cask else { return ([], true) }
        var found: [App] = []
        func add(_ app: App) {
            if !found.contains(where: { $0.path == app.path }) { found.append(app) }
        }
        func named(_ names: [String]) -> App? { apps.first { names.contains(($0.path as NSString).lastPathComponent) } }
        if package.appPaths.isEmpty {
            named(package.apps).map(add)
        }
        for path in package.appPaths {
            let exact = Paths.normalize(path)
            (apps.first { Paths.normalize($0.path) == exact } ?? (byName ? named([(path as NSString).lastPathComponent]) : nil)).map(add)
        }

        let folders = Set(AppFinder.folders(home: home).map(Paths.normalize))
        let places = package.places.flatMap { ZapList.expand($0, home: home) }.filter { !folders.contains($0) }
        for app in apps {
            let path = Paths.normalize(app.path)
            if places.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { add(app) }
        }

        let receipts = package.receipts.flatMap { pattern in
            pkgutil(["--pkgs=" + pattern]).split(separator: "\n").map(String.init)
        }.filter { !$0.hasPrefix("com.apple.") }
        for id in receipts {
            let root = Leftovers.receiptRoot(id, pkgutil: pkgutil)
            let folders = pkgutil(["--files", id, "--only-dirs"]).split(separator: "\n").map(String.init)
            let installed = Set(([root] + folders.filter { $0.lowercased().hasSuffix(".app") }
                .map { (root as NSString).appendingPathComponent($0) }).map(Paths.normalize))
            for app in apps {
                let path = Paths.normalize(app.path)
                // A .pkg can also install straight into the app's bundle.
                if installed.contains(path) || Paths.normalize(root).hasPrefix(path + "/") { add(app) }
            }
        }
        return (found, !package.hasInstaller || !found.isEmpty || !receipts.isEmpty)
    }
}

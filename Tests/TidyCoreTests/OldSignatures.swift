@testable import TidyCore

// What the tests from before phase 18 call, on top of what replaced it: brew that always answers, with a Caskroom
// that holds just what it lists, and no .pkg receipts. They stay as they were.

extension Brew {
    static func installed(query: ([String]) -> String) -> [BrewPackage] {
        inventory(query: { query($0) }, caskroom: []).packages
    }
}

extension Candidates {
    static func combine(apps: [App], packages: [BrewPackage]) -> [Candidate] {
        find(apps: apps, brew: BrewInventory(packages: packages), home: "/nowhere", pkgutil: { _ in "" }).list
    }

    static func app(at path: String, in candidates: [Candidate]) -> Candidate? {
        app(at: path, in: Found(list: candidates, brewProblem: nil, unknownReason: nil, formulaeProblem: nil,
                                 packages: candidates.compactMap(\.package)),
            home: "/nowhere", pkgutil: { _ in "" })
    }
}

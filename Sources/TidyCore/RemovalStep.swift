import Foundation

/// What happens to one item, the same for `Remover.run` (the command) and `Remover.execute` (a GUI):
/// check it, stop its launchd job, reset its app's privacy permissions, check it again, move it to the Trash.
/// Nothing here asks anything and nothing here uses sudo; `run` adds its own sudo batch on top.
extension Remover {
    /// How one item went. `destination` is nil when it stayed, and then `error` says why.
    struct Step {
        var destination: String?
        var error: TidyError?
        /// How stopping its launchd job went, and its privacy reset: lines to show under the item.
        var job: String?
        var reset: (ok: Bool, line: String)?
    }

    /// Moves `item` to the Trash without root. The caller shows the result and logs it as moved or failed;
    /// the launchd job and the privacy reset are logged here, before that, as they happen first.
    static func trashOne(
        _ item: RemovalPlan.Item,
        of plan: RemovalPlan,
        resetPrivacy: Bool,
        log: Log,
        launchctl: ([String]) -> (status: Int32, message: String),
        tccutil: ([String]) -> (status: Int32, message: String),
        trashItem: (String) throws -> String,
        record: (() throws -> Void) -> Void
    ) -> Step {
        var step = Step()
        do {
            // First of all: for something protected or replaced, no job is stopped and nothing is reset either.
            try plan.check(item)
            if Launchctl.domain(of: item.path) == .user {
                step.job = stopJob(before: item, of: plan, log: log, bootout: launchctl, record: record)
            }
            if resetPrivacy { step.reset = resetPermissions(before: item, of: plan, log: log, tccutil: tccutil, record: record) }
            step.destination = try Trash.move(item.path, home: plan.home, own: plan.own) { path in
                try item.checkUnchanged(at: path)  // the last thing before the move
                return try trashItem(path)
            }
        } catch let error as TidyError {
            step.error = error
        } catch {
            step.error = TidyError("\(error)")
        }
        return step
    }

    /// Runs the privacy reset of the app `item` (never for a path the Trash would refuse); the line to show under it.
    static func resetPermissions(
        before item: RemovalPlan.Item,
        of plan: RemovalPlan,
        log: Log,
        tccutil: ([String]) -> (status: Int32, message: String),
        record: (() throws -> Void) -> Void
    ) -> (ok: Bool, line: String)? {
        guard let reset = plan.privacy.first(where: { $0.app == item.path }),
              Denylist.reason(for: item.path, home: plan.home, own: plan.own) == nil else { return nil }
        let command = "tccutil " + Tccutil.reset(reset.bundleID).joined(separator: " ")
        let (status, message) = tccutil(Tccutil.reset(reset.bundleID))
        if status == 0 {
            record { try log.reset(reset.app, "privacy permissions: \(command)") }
            return (true, "    reset   privacy permissions of \(reset.name)")
        }
        let why = message.isEmpty ? "tccutil failed (exit \(status))" : message
        record { try log.failed(reset.app, error: "privacy permissions: \(command): \(why)", sudo: false) }
        return (false, "    FAILED  privacy permissions of \(reset.name): " + why)
    }

    /// Stops the launchd job of `item` before its plist goes, never for a path the Trash would refuse, and logs
    /// how that went, whatever launchctl answered; the line to show under the item. `bootout` runs launchctl
    /// with these arguments: for a daemon through sudo, whose message then goes straight to the terminal, so
    /// only its exit status is known.
    static func stopJob(
        before item: RemovalPlan.Item,
        of plan: RemovalPlan,
        log: Log,
        bootout: ([String]) -> (status: Int32, message: String),
        record: (() throws -> Void) -> Void
    ) -> String? {
        guard let domain = Launchctl.domain(of: item.path),
              Denylist.reason(for: item.path, home: plan.home, own: plan.own) == nil else { return nil }
        let arguments = Launchctl.bootout(item.path, in: domain)
        let answer = bootout(arguments)
        let command = ((domain == .system ? ["sudo", "-n", "/bin/launchctl"] : ["launchctl"]) + arguments.dropLast())
            .joined(separator: " ")
        let how = "exit \(answer.status)"
        record { try log.bootout(item.path, command + ": " + how + (answer.message.isEmpty ? "" : ": " + answer.message),
                                 sudo: domain == .system) }
        if answer.status == 0 { return "    stopped its launchd job" }
        // Only launchctl's first line: the second is its stock "Try re-running the command as root", which
        // misleads here (root doesn't help for the user's own agents). The log keeps the whole message.
        let message = answer.message.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return "    " + (domain == .system ? "sudo launchctl bootout: " : "launchctl bootout: ") + how
            + (message.isEmpty ? "" : " (\(message))")
    }
}

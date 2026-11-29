import Foundation
import IslandCore

/// Turns the permission hook on and off in each app's own settings file. Only ever called from
/// the switches in Ajustes → IA.
struct ApprovalHookInstaller {
    var home = FileManager.default.homeDirectoryForCurrentUser
    var executable = Bundle.main.executablePath ?? "/Applications/Isla.app/Contents/MacOS/Isla"

    func file(for source: AlertSource) -> URL {
        home.appending(path: source == .codex ? ".codex/hooks.json" : ".claude/settings.json")
    }

    func command(for source: AlertSource, hook: ApprovalHookConfig = .permission) -> String {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        // If Isla is gone or fails, the hook stays silent and the app carries on as usual.
        let silence = hook.marker == ApprovalHookConfig.question.marker ? ">/dev/null 2>&1" : "2>/dev/null"
        return "\(quoted) \(hook.marker) \(source.rawValue) \(silence) || true"
    }

    func isInstalled(_ source: AlertSource, hook: ApprovalHookConfig = .permission) -> Bool {
        (try? Data(contentsOf: file(for: source))).map(hook.isInstalled) ?? false
    }

    func modeWarning(_ source: AlertSource) -> String? {
        if source == .codex {
            return (try? String(contentsOf: home.appending(path: ".codex/config.toml"), encoding: .utf8))
                .flatMap(ApprovalModeWarning.codex)
        }
        return (try? Data(contentsOf: file(for: source))).flatMap(ApprovalModeWarning.claude)
    }

    func set(_ installed: Bool, for source: AlertSource, hook: ApprovalHookConfig = .permission) throws {
        let manager = FileManager.default
        let target = file(for: source).resolvingSymlinksInPath()
        let existing = manager.fileExists(atPath: target.path) ? try Data(contentsOf: target) : nil
        let updated: Data
        if installed {
            guard manager.fileExists(atPath: target.deletingLastPathComponent().path) else { throw NotFound(app: source.title) }
            updated = try hook.installing(into: existing, command: command(for: source, hook: hook))
        } else {
            guard let existing, hook.isInstalled(in: existing) else { return }
            updated = try hook.removing(from: existing)
        }
        let permissions = (try? manager.attributesOfItem(atPath: target.path))?[.posixPermissions]
        if let existing {
            let backup = target.appendingPathExtension("isla-backup")
            try existing.write(to: backup, options: .atomic)
            try manager.setAttributes([.posixPermissions: permissions ?? 0o600], ofItemAtPath: backup.path)
        }
        try updated.write(to: target, options: .atomic)
        try manager.setAttributes([.posixPermissions: permissions ?? 0o600], ofItemAtPath: target.path)
    }

    struct NotFound: LocalizedError {
        let app: String
        var errorDescription: String? { "No encuentro \(app) en este Mac." }
    }
}

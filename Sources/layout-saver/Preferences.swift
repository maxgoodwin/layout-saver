import Foundation

/// User-configurable settings, backed by UserDefaults so they survive relaunches
/// (including relaunches driven by `brew services`).
enum Preferences {
    private static let defaults = UserDefaults.standard

    private enum Key {
        static let lastUsedLayoutID = "lastUsedLayoutID"
        static let autoApplyEnabled = "autoApplyEnabled"
        static let driftEnabled = "driftEnabled"
        static let driftIntervalMinutes = "driftIntervalMinutes"
        static let driftDisplayUUID = "driftDisplayUUID"
    }

    /// Remembers the last-applied layout so the menu can show it as a quick default,
    /// and so auto-apply can disambiguate when several saved layouts share a
    /// fingerprint (see `AppDelegate.checkForAutoApply`).
    static var lastUsedLayoutID: UUID? {
        get {
            guard let raw = defaults.string(forKey: Key.lastUsedLayoutID) else { return nil }
            return UUID(uuidString: raw)
        }
        set { defaults.set(newValue?.uuidString, forKey: Key.lastUsedLayoutID) }
    }

    /// Whether layout-saver should automatically apply a matching saved layout when it
    /// detects the connected monitor set has changed. Defaults to on; there's no
    /// stored value yet the first time this is read, so fall back to `true` rather
    /// than UserDefaults' usual `false` default for missing Bool keys.
    static var autoApplyEnabled: Bool {
        get {
            if defaults.object(forKey: Key.autoApplyEnabled) == nil { return true }
            return defaults.bool(forKey: Key.autoApplyEnabled)
        }
        set { defaults.set(newValue, forKey: Key.autoApplyEnabled) }
    }

    /// Whether windows are periodically nudged to avoid OLED burn-in. Off by default.
    static var driftEnabled: Bool {
        get { defaults.bool(forKey: Key.driftEnabled) }
        set { defaults.set(newValue, forKey: Key.driftEnabled) }
    }

    /// Minutes between drift nudges. Defaults to 10 and never goes below 1.
    static var driftIntervalMinutes: Int {
        get {
            let stored = defaults.integer(forKey: Key.driftIntervalMinutes)
            return stored == 0 ? 10 : max(1, stored)
        }
        set { defaults.set(max(1, newValue), forKey: Key.driftIntervalMinutes) }
    }

    /// The only display whose windows drift. Nil means drift moves nothing.
    static var driftDisplayUUID: String? {
        get { defaults.string(forKey: Key.driftDisplayUUID) }
        set { defaults.set(newValue, forKey: Key.driftDisplayUUID) }
    }
}

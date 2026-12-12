import Foundation

extension AppDelegate {
    /// Import only BLEUnlock's configuration. Keep login credentials and event scripts
    /// isolated. The per-user migration runs once, even if no original was installed.
    func migratePreferences() -> Bool {
        return migrateSettings(from: prefs.persistentDomain(forName: "jp.sone.BLEUnlock") ?? [:], to: prefs)
    }
}

func migrateSettings(from source: [String: Any], to prefs: UserDefaults) -> Bool {
    guard !prefs.bool(forKey: "didImportOriginal") else { return false }
    let keys = ["device", "lockRSSI", "unlockRSSI", "timeout", "lockDelay", "thresholdRSSI",
                "passiveMode", "pauseItunes", "wakeOnProximity", "wakeWithoutUnlocking",
                "screensaver", "sleepDisplay", "launchAtLogin"]
    for key in keys where prefs.object(forKey: key) == nil {
        if key == "device" {
            guard let value = source[key] as? String, UUID(uuidString: value) != nil else { continue }
            prefs.set(value, forKey: key)
        } else if let value = source[key] as? NSNumber {
            prefs.set(value, forKey: key)
        }
    }
    prefs.set(true, forKey: "didImportOriginal")
    return prefs.bool(forKey: "launchAtLogin")
}

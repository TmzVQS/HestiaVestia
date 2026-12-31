import AppIntents

struct HestiaVestiaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AllOffIntent(), phrases: ["Éteins tout avec \(.applicationName)", "Éteins les lumières avec \(.applicationName)"], shortTitle: "Tout éteindre", systemImageName: "lightbulb.slash")
        AppShortcut(intent: RunAmbianceIntent(), phrases: ["Active une ambiance avec \(.applicationName)", "Active \(\.$scene) avec \(.applicationName)"], shortTitle: "Ambiance", systemImageName: "sparkles")
        AppShortcut(intent: SetPowerIntent(), phrases: ["Commande un appareil avec \(.applicationName)"], shortTitle: "Appareil", systemImageName: "power")
    }
}

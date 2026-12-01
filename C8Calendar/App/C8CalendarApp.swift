import SwiftUI
import SwiftData

@main
struct C8CalendarApp: App {
    @StateObject private var store = CalendarStore(inMemory: ProcessInfo.processInfo.arguments.contains("-uiTesting"))
    @StateObject private var settings = AppSettings.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(store.device)
                .environmentObject(settings)
                .modelContainer(store.container)
                .task {
                    #if DEBUG
                    DebugHooks.run(store)
                    #endif
                    WatchBridge.shared.activate(store: store)
                    store.bump()
                    await store.syncAll()
                }
                .task {
                    // Periodic sync while the app is open (Settings → Calendar & Views → Sync).
                    while !Task.isCancelled {
                        let minutes = max(settings.syncMinutes, 1)
                        try? await Task.sleep(for: .seconds(minutes * 60))
                        if settings.syncMinutes > 0 { await store.syncAll() }
                    }
                }
                #if targetEnvironment(macCatalyst)
                .modifier(MacUpdatePrompt())
                #endif
                .onChange(of: settings.accentHex) { _, _ in store.bump() }
                .onChange(of: settings.use24Hour) { _, _ in store.bump() }
                .onChange(of: settings.specialCalendars) { _, _ in store.bump() }
                .onChange(of: settings.specialLatitude) { _, _ in store.bump() }
                .onChange(of: settings.specialLongitude) { _, _ in store.bump() }
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await store.syncAll() } }
        }
    }
}

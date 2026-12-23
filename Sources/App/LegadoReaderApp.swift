import SwiftUI

@main
struct LegadoReaderApp: App {
    init() {
        BundledFontRegistry.registerIfNeeded()
        let config = StorageManager.shared.readerConfig
        AppPalette.setActiveGlassTheme(config.effectiveAppGlassTheme)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                ContentView.applyWindowAppearance(config.effectiveAppAppearanceMode)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

import SwiftUI

@main
struct PoserApp: App {
    @AppStorage("poser.appearance") private var appearance = "system"

    #if DEBUG
    init() {
        guard ProcessInfo.processInfo.arguments.contains("-PoserShowWelcome") else { return }
        for key in ["poser.onboarding", "poser.didHandOver"] { UserDefaults.standard.removeObject(forKey: key) }
    }
    #endif

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .tint(.poserLink)
                .preferredColorScheme(colorScheme)
        }
    }
}

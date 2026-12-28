import SwiftUI

@main
struct PoserApp: App {
    @AppStorage("poser.appearance") private var appearance = "system"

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

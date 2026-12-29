import SwiftUI

@main
struct PoserApp: App {
    #if DEBUG
    init() {
        guard ProcessInfo.processInfo.arguments.contains("-PoserShowWelcome") else { return }
        for key in ["poser.onboarding", "poser.sawWelcome", "poser.lastShoot", "poser.places", "poser.suggested"] + DemoAccounts.keys { UserDefaults.standard.removeObject(forKey: key) }
        FirebaseAccounts()?.forget()
    }
    #endif

    var body: some Scene {
        WindowGroup {
            HomeView()
                .task {
                    PoseBodyRenderer.warmUp()
                    BodyReader.warmUp()
                }
                .tint(.poserLink)
                .modifier(AppearanceSetting())
        }
    }
}

private struct AppearanceSetting: ViewModifier {
    @AppStorage("poser.appearance") private var appearance = "system"

    func body(content: Content) -> some View {
        content
            .onAppear(perform: apply)
            .onChange(of: appearance) { apply() }
    }

    /// Set on the window, because a screen that is already open ignores a new preferredColorScheme.
    private func apply() {
        let style: UIUserInterfaceStyle = switch appearance {
        case "light": .light
        case "dark": .dark
        default: .unspecified
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
}

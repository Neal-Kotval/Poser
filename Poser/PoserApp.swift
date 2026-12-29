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
            WhenUnlocked {
                HomeView()
                    .task {
                        PoseBodyRenderer.warmUp()
                        BodyReader.warmUp()
                    }
            }
                .tint(.poserLink)
                .modifier(AppearanceSetting())
        }
    }
}

/// Waits for the phone to be unlocked before opening the library, because a locked one would look empty.
private struct WhenUnlocked<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var unlocked = UIApplication.shared.isProtectedDataAvailable

    var body: some View {
        Group {
            if unlocked { content() } else { Color.poserPage.ignoresSafeArea() }
        }
        .onAppear { if UIApplication.shared.isProtectedDataAvailable { unlocked = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in unlocked = true }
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

import BackgroundTasks
import BodyCore
import SwiftUI

@main
struct BodyTrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { AppModel.shared.open($0) }
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .active: AppModel.shared.becameActive()
            case .background: AppModel.shared.enteredBackground()
            default: break
            }
        }
        .backgroundTask(.appRefresh(AppModel.refreshTask)) {
            await AppModel.shared.backgroundRefresh()
        }
    }
}

enum Theme {
    static let background = Color(red: 0.059, green: 0.075, blue: 0.102)
    static let accent = Color(red: 0.31, green: 0.78, blue: 0.55)
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Runs for every start, also the ones iOS makes in the background for the scale, Health or the Watch.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        AppModel.shared.launch()
        return true
    }
}

struct RootView: View {
    @StateObject private var app = AppModel.shared

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch app.sessionMode {
            case .paired:
                WebScreen().ignoresSafeArea()
            case .fallback:
                FallbackHomeView().environmentObject(app)
            case .none:
                PairView()
            }
        }
        .sheet(item: $app.sheet) { screen in
            NativeScreen(screen: screen).environmentObject(app).preferredColorScheme(.dark).tint(Theme.accent)
        }
    }
}

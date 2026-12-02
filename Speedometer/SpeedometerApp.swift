import SwiftData
import SwiftUI

@main
struct SpeedometerApp: App {

    /// AT Protocol のアカウント状態。公開機能を使わなくてもアプリは完全に動く
    @State private var account = ATAccount()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(account)
        }
        .modelContainer(for: SpeedRecord.self)
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            SpeedometerScreen()
                .tabItem {
                    Label(String(localized: "速度計"), systemImage: "gauge.with.needle")
                }

            RecordListView()
                .tabItem {
                    Label(String(localized: "記録"), systemImage: "list.bullet.rectangle")
                }

            NavigationStack {
                AccountSettingsView()
            }
            .tabItem {
                Label(String(localized: "設定"), systemImage: "gearshape")
            }
        }
    }
}

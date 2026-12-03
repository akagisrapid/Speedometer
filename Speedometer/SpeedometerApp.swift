import SwiftData
import SwiftUI

@main
struct SpeedometerApp: App {

    var body: some Scene {
        WindowGroup {
            RootView()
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
                SettingsView()
            }
            .tabItem {
                Label(String(localized: "設定"), systemImage: "gearshape")
            }
        }
    }
}

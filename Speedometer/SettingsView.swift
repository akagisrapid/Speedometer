import SwiftUI

struct SettingsView: View {

    @AppStorage("speedUnit") private var unitRaw: String = SpeedUnit.deviceDefault.rawValue

    var body: some View {
        Form {
            Section {
                Picker(String(localized: "速度の単位"), selection: $unitRaw) {
                    ForEach(SpeedUnit.allCases) { Text($0.symbol).tag($0.rawValue) }
                }
            }

            Section {
                Text(String(localized: "駅データ出典: 国土数値情報（鉄道データ）国土交通省"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(String(localized: "設定"))
    }
}

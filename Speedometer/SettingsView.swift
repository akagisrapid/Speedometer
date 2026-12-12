import SwiftUI

struct SettingsView: View {

    @AppStorage("speedUnit") private var unitRaw: String = SpeedUnit.deviceDefault.rawValue
    @AppStorage("accelerationUnit") private var accelerationUnit: AccelerationUnit = .perSecond
    @AppStorage(SpeedTracker.logEnabledKey) private var gpsLog = false

    var body: some View {
        Form {
            Section {
                Picker(String(localized: "速度の単位"), selection: $unitRaw) {
                    ForEach(SpeedUnit.allCases) { Text($0.symbol).tag($0.rawValue) }
                }
                Picker(String(localized: "加速度の単位"), selection: $accelerationUnit) {
                    ForEach(AccelerationUnit.allCases) { u in
                        Text(u.symbol(speedUnit: SpeedUnit(rawValue: unitRaw) ?? .kmh)).tag(u)
                    }
                }
            }

            Section {
                Toggle(String(localized: "測位ログを保存"), isOn: $gpsLog)
            } footer: {
                Text(String(localized: "受け取った位置情報をそのまま CSV に保存します（開発用）。ファイル App の「このiPhone内」→ Speedoshare → GPSLog から取り出せます。"))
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

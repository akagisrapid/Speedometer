import SwiftUI
import UIKit

/// シェアする内容を確定させたスナップショット。
/// シェアボタンを押した瞬間に生成し、以降 GPS が動いても値は変わらない。
struct ShareSnapshot {
    enum Kind {
        /// 今この瞬間の速度
        case instant(speedMPS: Double)
        /// 記録区間のサマリー
        case session(summary: SessionSummary, metric: SummaryMetric)
    }

    let kind: Kind
    let vehicle: Vehicle
    let unit: SpeedUnit
    let photo: UIImage?
    let capturedAt: Date

    var speedMPS: Double {
        switch kind {
        case .instant(let s): s
        case .session(let summary, let metric): metric.value(from: summary)
        }
    }

    var headline: String {
        switch kind {
        case .instant: String(localized: "現在速度")
        case .session(_, let metric): metric.displayName
        }
    }

    /// SNS 本文の下書き
    var shareText: String {
        let speed = unit.formattedWithSymbol(fromMetersPerSecond: speedMPS)
        switch kind {
        case .instant:
            return String(localized: "\(vehicle.displayName) \(speed)")
        case .session(let summary, _):
            let distance = unit.formattedDistance(meters: summary.distance)
            let duration = Duration.seconds(summary.elapsed)
                .formatted(.time(pattern: .hourMinuteSecond))
            return String(localized: "\(vehicle.displayName) \(headline) \(speed) / \(distance) / \(duration)")
        }
    }
}

// MARK: - カード本体

struct ShareCardView: View {
    let snapshot: ShareSnapshot

    private var profile: VehicleProfile {
        .profile(for: snapshot.vehicle)
    }

    var body: some View {
        ZStack {
            if let photo = snapshot.photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
            } else {
                profile.theme.faceColor
            }

            // 文字の可読性確保のためのグラデーション
            LinearGradient(
                colors: [.black.opacity(0.05), .black.opacity(0.75)],
                startPoint: .center, endPoint: .bottom
            )

            VStack {
                HStack(spacing: 8) {
                    Image(systemName: snapshot.vehicle.symbolName)
                    Text(snapshot.vehicle.displayName)
                    Spacer()
                    Text(snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened))
                }
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .shadow(radius: 4)

                Spacer()

                AnalogGaugeView(speedMPS: snapshot.speedMPS,
                                unit: snapshot.unit,
                                profile: profile)
                    .frame(width: 460, height: 460)
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 8)

                Spacer()

                VStack(alignment: .leading, spacing: 6) {
                    Text(snapshot.headline)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))

                    HStack(alignment: .lastTextBaseline, spacing: 10) {
                        Text(snapshot.unit.formattedInteger(fromMetersPerSecond: snapshot.speedMPS))
                            .font(.system(size: 130, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(snapshot.unit.symbol)
                            .font(.system(size: 44, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .foregroundStyle(.white)

                    if case .session(let summary, _) = snapshot.kind {
                        HStack(spacing: 20) {
                            metricChip(label: String(localized: "距離"),
                                       value: snapshot.unit.formattedDistance(meters: summary.distance))
                            metricChip(label: String(localized: "時間"),
                                       value: Duration.seconds(summary.elapsed)
                                        .formatted(.time(pattern: .hourMinuteSecond)))
                            if !summary.isReliable {
                                metricChip(label: String(localized: "測位"),
                                           value: String(localized: "欠損あり"))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .shadow(radius: 6)
            }
            .padding(48)
        }
        .frame(width: 1080, height: 1350)   // Instagram / X 兼用の 4:5
        .clipped()
    }

    private func metricChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.65))
            Text(value)
                .font(.system(size: 28, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }
}

// MARK: - 書き出し

enum ShareCardRenderer {

    /// カードを PNG として一時ファイルに書き出し、その URL を返す。
    /// ShareLink には Image ではなくファイル URL を渡したほうが
    /// 連携先アプリでの扱いが安定する。
    @MainActor
    static func render(_ snapshot: ShareSnapshot) -> URL? {
        let renderer = ImageRenderer(content: ShareCardView(snapshot: snapshot))
        renderer.scale = 1.0   // すでに 1080pt で組んでいるので等倍でよい
        renderer.isOpaque = true

        guard let image = renderer.uiImage,
              let data = image.pngData() else { return nil }

        let name = "speed-\(Int(snapshot.capturedAt.timeIntervalSince1970)).png"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

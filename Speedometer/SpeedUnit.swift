import Foundation

/// 表示用の速度単位。
/// アプリ内部では速度を常に m/s で保持し、表示・共有の直前にだけ変換する。
/// こうしておくと、記録済みデータを後から単位切り替えしても値が壊れない。
enum SpeedUnit: String, CaseIterable, Identifiable, Codable, Sendable {
    case kmh
    case mph

    var id: String { rawValue }

    /// 1 m/s あたりの表示値
    private var factor: Double {
        switch self {
        case .kmh: 3.6
        case .mph: 2.236_936_292_054_402
        }
    }

    var symbol: String {
        switch self {
        case .kmh: String(localized: "km/h", comment: "速度単位")
        case .mph: String(localized: "mph", comment: "速度単位")
        }
    }

    /// 読み上げ用（VoiceOver・シェア文言）
    var accessibleName: String {
        switch self {
        case .kmh: String(localized: "キロメートル毎時")
        case .mph: String(localized: "マイル毎時")
        }
    }

    func value(fromMetersPerSecond mps: Double) -> Double {
        mps * factor
    }

    func metersPerSecond(from value: Double) -> Double {
        value / factor
    }

    /// 端末のロケールから既定の単位を決める。
    /// 米国・英国は道路速度に mph を使うため mph、それ以外は km/h。
    static var deviceDefault: SpeedUnit {
        switch Locale.current.measurementSystem {
        case .us, .uk: .mph
        default: .kmh
        }
    }

    /// 大きな数字表示用。整数に丸めてロケールの数字形式で返す。
    func formattedInteger(fromMetersPerSecond mps: Double) -> String {
        let v = max(0, value(fromMetersPerSecond: mps))
        return v.rounded().formatted(.number.precision(.fractionLength(0)))
    }

    /// 「123 km/h」形式
    func formattedWithSymbol(fromMetersPerSecond mps: Double,
                             fractionDigits: Int = 0) -> String {
        let v = max(0, value(fromMetersPerSecond: mps))
        let number = v.formatted(.number.precision(.fractionLength(fractionDigits)))
        return "\(number) \(symbol)"
    }
}

// MARK: - 距離単位（記録サマリー用）

extension SpeedUnit {
    /// 速度単位に対応する距離単位
    var distanceUnit: UnitLength {
        switch self {
        case .kmh: .kilometers
        case .mph: .miles
        }
    }

    func formattedDistance(meters: Double) -> String {
        let m = Measurement(value: meters, unit: UnitLength.meters)
        let converted = m.converted(to: distanceUnit)
        let digits = converted.value < 10 ? 2 : 1
        return converted.formatted(
            .measurement(width: .abbreviated,
                         usage: .asProvided,
                         numberFormatStyle: .number.precision(.fractionLength(digits)))
        )
    }
}

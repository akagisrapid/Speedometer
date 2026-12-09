import CoreLocation
import SwiftUI

// MARK: - 乗り物

enum Vehicle: String, CaseIterable, Identifiable, Codable, Sendable {
  case bicycle
  case motorcycle
  case car
  case train  // 在来線
  case shinkansen  // 新幹線・高速鉄道

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .bicycle: String(localized: "自転車")
    case .motorcycle: String(localized: "バイク")
    case .car: String(localized: "車")
    case .train: String(localized: "電車")
    case .shinkansen: String(localized: "新幹線")
    }
  }

  /// ランカーブを出すか。駅間・坂の加減速に意味がある自転車と鉄道だけ
  var showsRunCurve: Bool {
    self == .bicycle || self == .train || self == .shinkansen
  }

  /// 乗客として乗る乗り物か。運転しないので走行中もシェアできる
  var isPassenger: Bool { self == .train || self == .shinkansen }

  var symbolName: String {
    switch self {
    case .bicycle: "bicycle"
    case .motorcycle: "motorcycle"
    case .car: "car.fill"
    case .train: "tram.fill"
    case .shinkansen: "train.side.front.car"
    }
  }
}

// MARK: - 目盛りスケール

/// 単位ごとに独立して定義する。mph は km/h の換算値ではなく、
/// その単位で切りの良い最大値・刻みを持たせる（400km/h → 250mph）。
struct GaugeScale: Sendable {
  let maxValue: Double
  let majorTick: Double
  let minorTick: Double
  /// レッドゾーン開始値（nil なら描画しない）
  let redlineFrom: Double?
}

// MARK: - 見た目テーマ

struct GaugeTheme: Sendable {
  /// 値 0 のときの針の角度。SwiftUI 基準（0° = 3時方向、時計回り）
  let startAngle: Angle
  /// 0 から最大値までの掃引角
  let sweepAngle: Angle

  let faceColor: Color
  let rimColor: Color
  let tickColor: Color
  let minorTickColor: Color
  let labelColor: Color
  let needleColor: Color
  let redlineColor: Color
  let accentColor: Color

  /// 針の太さ（半径に対する比率）
  let needleWidthRatio: Double
  /// 針が中心の反対側へ伸びる長さ（半径に対する比率）。
  /// 0.12 を超えると中央の数値・乗り物名に重なる
  let needleTailRatio: Double
  /// 目盛り数字のフォント
  let labelFont: Font
  /// デジタル数値のフォント
  let readoutFont: Font
}

// MARK: - プロファイル

struct VehicleProfile: Sendable {
  let vehicle: Vehicle
  let theme: GaugeTheme

  /// CoreLocation に渡す活動種別。OS 側のフィルタ挙動が変わるため実質的な意味がある。
  let activityType: CLActivityType

  /// これ未満の速度はノイズとみなして 0 に丸める [m/s]
  let noiseFloor: Double

  /// 速度平滑化の EMA 係数（大きいほど機敏、小さいほど重い）
  let smoothingAlpha: Double

  /// 針アニメーションの応答時間 [s]（大きいほど重い針）
  let needleResponse: Double

  /// 単位ごとのスケール
  private let scales: [SpeedUnit: GaugeScale]

  func scale(for unit: SpeedUnit) -> GaugeScale {
    scales[unit] ?? scales[.kmh]!
  }

  // MARK: プロファイル定義

  static func profile(for vehicle: Vehicle) -> VehicleProfile {
    switch vehicle {
    case .bicycle: bicycle
    case .motorcycle: motorcycle
    case .car: car
    case .train: train
    case .shinkansen: shinkansen
    }
  }

  /// サイクルコンピュータ風。白地・細身・キビキビ動く針。
  static let bicycle = VehicleProfile(
    vehicle: .bicycle,
    theme: GaugeTheme(
      startAngle: .degrees(150), sweepAngle: .degrees(240),
      faceColor: Color(white: 0.97),
      rimColor: Color(white: 0.80),
      tickColor: Color(white: 0.20),
      minorTickColor: Color(white: 0.55),
      labelColor: Color(white: 0.15),
      needleColor: Color(red: 0.10, green: 0.65, blue: 0.45),
      redlineColor: .orange,
      accentColor: Color(red: 0.10, green: 0.65, blue: 0.45),
      needleWidthRatio: 0.020, needleTailRatio: 0.08,
      labelFont: .system(size: 13, weight: .medium, design: .rounded),
      readoutFont: .system(size: 160, weight: .semibold, design: .rounded)
    ),
    activityType: .fitness,
    noiseFloor: 0.6,  // 歩行未満の揺れを切る
    smoothingAlpha: 0.45,
    needleResponse: 0.20,
    scales: [
      .kmh: GaugeScale(maxValue: 60, majorTick: 10, minorTick: 2, redlineFrom: nil),
      .mph: GaugeScale(maxValue: 40, majorTick: 5, minorTick: 1, redlineFrom: nil),
    ]
  )

  /// スポーツバイク風。黒地・レッドゾーン・長く鋭い針。
  static let motorcycle = VehicleProfile(
    vehicle: .motorcycle,
    theme: GaugeTheme(
      startAngle: .degrees(140), sweepAngle: .degrees(260),
      faceColor: Color(white: 0.06),
      rimColor: Color(white: 0.28),
      tickColor: .white,
      minorTickColor: Color(white: 0.62),
      labelColor: .white,
      needleColor: Color(red: 0.95, green: 0.18, blue: 0.18),
      redlineColor: Color(red: 0.85, green: 0.12, blue: 0.12),
      accentColor: Color(red: 0.95, green: 0.18, blue: 0.18),
      needleWidthRatio: 0.024, needleTailRatio: 0.12,
      labelFont: .system(size: 14, weight: .bold, design: .default),
      readoutFont: .system(size: 170, weight: .bold, design: .default)
    ),
    activityType: .automotiveNavigation,
    noiseFloor: 1.0,
    smoothingAlpha: 0.40,
    needleResponse: 0.22,
    scales: [
      .kmh: GaugeScale(maxValue: 200, majorTick: 20, minorTick: 5, redlineFrom: 140),
      .mph: GaugeScale(maxValue: 120, majorTick: 10, minorTick: 2, redlineFrom: 90),
    ]
  )

  /// 乗用車風。アンバー照明・大きめのダイヤル・やや粘る針。
  static let car = VehicleProfile(
    vehicle: .car,
    theme: GaugeTheme(
      startAngle: .degrees(150), sweepAngle: .degrees(240),
      faceColor: Color(white: 0.09),
      rimColor: Color(white: 0.24),
      tickColor: Color(red: 1.0, green: 0.82, blue: 0.55),
      minorTickColor: Color(red: 0.75, green: 0.60, blue: 0.40),
      labelColor: Color(red: 1.0, green: 0.86, blue: 0.62),
      needleColor: Color(red: 1.0, green: 0.55, blue: 0.10),
      redlineColor: Color(red: 0.90, green: 0.20, blue: 0.15),
      accentColor: Color(red: 1.0, green: 0.72, blue: 0.35),
      needleWidthRatio: 0.028, needleTailRatio: 0.10,
      labelFont: .system(size: 15, weight: .medium, design: .default),
      readoutFont: .system(size: 170, weight: .medium, design: .default)
    ),
    activityType: .automotiveNavigation,
    noiseFloor: 1.0,
    smoothingAlpha: 0.32,
    needleResponse: 0.30,
    scales: [
      .kmh: GaugeScale(maxValue: 180, majorTick: 20, minorTick: 5, redlineFrom: nil),
      .mph: GaugeScale(maxValue: 110, majorTick: 10, minorTick: 2, redlineFrom: nil),
    ]
  )

  /// 平成の日本車風の白文字盤（着せ替え「平成」）。スケール・針の重さは車と同じ。
  /// 180km/h で頭打ちになり、超えると針が振り切れて張り付く（角度計算のクランプ）
  static let heiseiCar = VehicleProfile(
    vehicle: .car,
    theme: GaugeTheme(
      startAngle: .degrees(135), sweepAngle: .degrees(270),
      faceColor: Color(red: 0.97, green: 0.96, blue: 0.93),
      rimColor: Color(white: 0.10),
      tickColor: Color(white: 0.05),
      minorTickColor: Color(white: 0.30),
      labelColor: Color(white: 0.05),
      needleColor: Color(red: 0.95, green: 0.22, blue: 0.10),
      redlineColor: Color(red: 0.85, green: 0.12, blue: 0.10),
      accentColor: Color(red: 0.90, green: 0.20, blue: 0.12),
      needleWidthRatio: 0.022, needleTailRatio: 0.12,
      labelFont: .system(size: 17, weight: .heavy).italic(),
      readoutFont: car.theme.readoutFont
    ),
    activityType: car.activityType,
    noiseFloor: car.noiseFloor,
    smoothingAlpha: car.smoothingAlpha,
    needleResponse: car.needleResponse,
    scales: car.scales
  )

  /// 在来線の運転台風。黒地・白目盛り・オレンジ針・ほぼ全周スケール。針は重い。
  static let train = VehicleProfile(
    vehicle: .train,
    theme: GaugeTheme(
      startAngle: .degrees(135), sweepAngle: .degrees(270),
      faceColor: Color(white: 0.04),
      rimColor: Color(white: 0.30),
      tickColor: .white,
      minorTickColor: Color(white: 0.70),
      labelColor: .white,
      needleColor: Color(red: 1.0, green: 0.45, blue: 0.05),
      redlineColor: Color(red: 0.85, green: 0.15, blue: 0.10),
      accentColor: Color(red: 1.0, green: 0.45, blue: 0.05),
      needleWidthRatio: 0.030, needleTailRatio: 0.12,
      labelFont: .system(size: 16, weight: .semibold, design: .default),
      readoutFont: .system(size: 165, weight: .semibold, design: .default)
    ),
    activityType: .otherNavigation,
    noiseFloor: 1.5,
    smoothingAlpha: 0.22,
    needleResponse: 0.45,
    scales: [
      // 在来線の最高速度は 160km/h（湖西線・北越急行など）。そこから上をレッドゾーンにする
      .kmh: GaugeScale(maxValue: 200, majorTick: 20, minorTick: 5, redlineFrom: 160),
      .mph: GaugeScale(maxValue: 120, majorTick: 10, minorTick: 2, redlineFrom: 100),
    ]
  )

  /// 新幹線・高速鉄道。400km/h（250mph）まで。針は最も重く、ゆったり動く。
  static let shinkansen = VehicleProfile(
    vehicle: .shinkansen,
    theme: GaugeTheme(
      startAngle: .degrees(135), sweepAngle: .degrees(270),
      faceColor: Color(white: 0.03),
      rimColor: Color(white: 0.34),
      tickColor: .white,
      minorTickColor: Color(white: 0.68),
      labelColor: .white,
      needleColor: Color(red: 0.20, green: 0.72, blue: 1.0),
      redlineColor: Color(red: 0.90, green: 0.25, blue: 0.35),
      accentColor: Color(red: 0.20, green: 0.72, blue: 1.0),
      needleWidthRatio: 0.026, needleTailRatio: 0.12,
      labelFont: .system(size: 14, weight: .semibold, design: .default),
      readoutFont: .system(size: 180, weight: .semibold, design: .default)
    ),
    activityType: .otherNavigation,
    noiseFloor: 2.0,
    smoothingAlpha: 0.18,  // 高速域はサンプル間の揺れが大きいので強めに平滑化
    needleResponse: 0.55,
    scales: [
      .kmh: GaugeScale(maxValue: 400, majorTick: 50, minorTick: 10, redlineFrom: 320),
      .mph: GaugeScale(maxValue: 250, majorTick: 25, minorTick: 5, redlineFrom: 200),
    ]
  )
}

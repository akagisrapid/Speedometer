import Charts
import SwiftUI

/// ランカーブ（横軸が距離、縦軸が速度）。記録詳細とシェア画像で使う
struct RunCurveView: View {
  let points: [RunPoint]
  let unit: SpeedUnit
  var color: Color = .accentColor
  /// 軸の文字と目盛り線の色
  var foreground: Color = .secondary
  var fontSize: CGFloat = 11
  /// 軸・目盛り・単位を出すか。シェア画像では線だけにする
  var showsAxes = true

  var body: some View {
    Chart {
      ForEach(Array(Self.thinned(points).enumerated()), id: \.offset) { _, p in
        let x = Measurement(value: p.distance, unit: UnitLength.meters)
          .converted(to: unit.distanceUnit).value
        let y = unit.value(fromMetersPerSecond: p.speed)
        AreaMark(x: .value("距離", x), y: .value("速度", y))
          .foregroundStyle(
            .linearGradient(
              colors: [color.opacity(0.45), color.opacity(0.05)],
              startPoint: .top, endPoint: .bottom))
        LineMark(x: .value("距離", x), y: .value("速度", y))
          .foregroundStyle(color)
          .lineStyle(StrokeStyle(lineWidth: fontSize * 0.2))
      }
    }
    .chartXAxis { axis }
    .chartYAxis { axis }
    .chartXAxis(showsAxes ? .automatic : .hidden)
    .chartYAxis(showsAxes ? .automatic : .hidden)
    .chartXAxisLabel(position: .bottomTrailing) {
      if showsAxes { label(unit.distanceUnit.symbol) }
    }
    .chartYAxisLabel(position: .topLeading) {
      if showsAxes { label(unit.symbol) }
    }
  }

  private var axis: some AxisContent {
    AxisMarks { _ in
      AxisGridLine().foregroundStyle(foreground.opacity(0.3))
      AxisValueLabel().font(.system(size: fontSize)).foregroundStyle(foreground)
    }
  }

  private func label(_ text: String) -> some View {
    Text(text).font(.system(size: fontSize)).foregroundStyle(foreground)
  }

  /// 1 秒 1 点だと長い乗車で数千点になるので、等間隔に間引いて 500 点以下にする。
  /// 時間で間引くので、停車（同じ距離に点が溜まる）は消えずに残る
  static func thinned(_ points: [RunPoint], limit: Int = 500) -> [RunPoint] {
    guard points.count > limit else { return points }
    let step = Double(points.count - 1) / Double(limit - 1)
    return (0..<limit).map { points[Int((Double($0) * step).rounded())] }
  }
}

#Preview {
  let points = (0...600).map { i -> RunPoint in
    let t = Double(i)
    let v = t < 300 ? min(t * 0.6, 80) : max(0, 80 - (t - 300) * 0.5)
    return RunPoint(distance: t * 40, speed: v)
  }
  RunCurveView(points: points, unit: .kmh, color: .orange)
    .frame(height: 200)
    .padding()
}

import SwiftUI

/// 新幹線の運転台にある横長の速度計（折れ線状の LED バー＋ATC 表示灯＋7セグ数値）。
/// 端末を横向きにしたときだけ使う。スケールは低速域が斜めに上がり、
/// 屈曲点から先が水平になる非線形の目盛り。
struct ShinkansenPanelView: View {

  let speedMPS: Double
  let unit: SpeedUnit
  var isStale: Bool = false

  private var value: Double { max(0, unit.value(fromMetersPerSecond: speedMPS)) }
  private var scale: GaugeScale { VehicleProfile.shinkansen.scale(for: unit) }
  /// 斜めの区間が終わる値（実機は 250km/h）
  private var kink: Double { unit == .kmh ? 250 : 150 }

  /// ATC 信号の段（km/h）。実際の信号ではなく、現在速度以上で最小の段を点灯させる飾り
  private static let atcSteps: [Double] = [30, 70, 120, 170, 220, 230, 255, 275, 300, 330, 350]

  private let ledOn = Color(red: 0.93, green: 0.88, blue: 1.0)
  private let ledOff = Color(red: 0.32, green: 0.26, blue: 0.36)
  private let lampOff = Color(red: 0.55, green: 0.32, blue: 0.16)
  private let segment = Color(red: 1.0, green: 0.38, blue: 0.12)

  var body: some View {
    GeometryReader { geo in
      let size = geo.size
      ZStack(alignment: .topLeading) {
        Canvas { ctx, size in drawScale(ctx, size) }
        if unit == .kmh { atcLamps(size) }
        readout(size)
          .position(x: size.width * 0.86, y: size.height * 0.82)
      }
      .opacity(isStale ? 0.45 : 1)
    }
    .padding(20)
    .background(Color(white: 0.06), in: RoundedRectangle(cornerRadius: 10))
    // 実機の灰色の枠
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.55), lineWidth: 6))
    // 実機に近い横長の比率を保つ（置き場所の大きさに引き伸ばされないように）
    .aspectRatio(2.1, contentMode: .fit)
    .accessibilityElement()
    .accessibilityLabel(Text(Vehicle.shinkansen.displayName))
    .accessibilityValue(
      Text("\(unit.formattedInteger(fromMetersPerSecond: speedMPS)) \(unit.accessibleName)"))
  }

  // MARK: 座標

  /// 値 → バー上の点。0 は左下、屈曲点で上端に達し、最大値は右端
  private func point(_ v: Double, _ s: CGSize) -> CGPoint {
    let x0 = s.width * 0.03
    let xk = s.width * 0.52
    let x1 = s.width * 0.95  // 右端の目盛り数字がはみ出さない位置
    let yBottom = s.height * 0.78
    let yTop = s.height * 0.40
    if v <= kink {
      let t = v / kink
      return CGPoint(x: x0 + (xk - x0) * t, y: yBottom + (yTop - yBottom) * t)
    }
    let t = min((v - kink) / (scale.maxValue - kink), 1)
    return CGPoint(x: xk + (x1 - xk) * t, y: yTop)
  }

  // MARK: 目盛りと LED バー

  private func drawScale(_ ctx: GraphicsContext, _ s: CGSize) {
    let band = s.height * 0.045
    let step = scale.minorTick / 5  // LED 1 個の幅

    // LED バー：短い縦線を並べ、現在値以下を点灯
    for v in stride(from: 0, through: scale.maxValue, by: step) {
      let p = point(v, s)
      var seg = Path()
      seg.move(to: CGPoint(x: p.x, y: p.y - band))
      seg.addLine(to: CGPoint(x: p.x, y: p.y))
      ctx.stroke(
        seg, with: .color(v <= value && v > 0 ? ledOn : ledOff),
        lineWidth: max(1, s.width * 0.0022))
    }

    // 目盛り線と数字（バーの下側）
    let label = Font.system(size: s.height * 0.065, weight: .medium)
    for v in stride(from: 0, through: scale.maxValue, by: scale.minorTick) {
      let p = point(v, s)
      let major = v.truncatingRemainder(dividingBy: scale.majorTick) == 0
      var tick = Path()
      tick.move(to: CGPoint(x: p.x, y: p.y + 2))
      tick.addLine(to: CGPoint(x: p.x, y: p.y + (major ? band * 0.9 : band * 0.45)))
      ctx.stroke(tick, with: .color(.white), lineWidth: major ? 1.5 : 1)
      if major {
        let text = Text(v.formatted(.number.precision(.fractionLength(0))))
          .font(label).foregroundStyle(.white)
        ctx.draw(text, at: CGPoint(x: p.x, y: p.y + band * 2.0))
      }
    }
  }

  // MARK: ATC 表示灯

  private func atcLamps(_ s: CGSize) -> some View {
    let d = s.height * 0.10
    let active = Self.atcSteps.first { $0 >= value.rounded() }
    return ForEach(Array(Self.atcSteps.enumerated()), id: \.offset) { i, v in
      // 実機と同じく横に等間隔で並べ、高さはバーの形に沿わせる
      let x = s.width * (0.05 + 0.83 * Double(i) / Double(Self.atcSteps.count - 1))
      let p = CGPoint(x: x, y: point(kink * min(1, x / s.width / 0.52), s).y)
      let lit = v == active
      Text(v.formatted(.number.precision(.fractionLength(0))))
        .font(.system(size: d * 0.42, weight: .medium))
        .foregroundStyle(lit ? Color.black.opacity(0.6) : .white.opacity(0.85))
        .frame(width: d, height: d)
        .background(lit ? Color.white : lampOff, in: Circle())
        .shadow(color: lit ? .white : .clear, radius: d * 0.3)
        .position(x: p.x, y: p.y - s.height * 0.22)
    }
  }

  // MARK: 7セグ数値

  private func readout(_ s: CGSize) -> some View {
    let h = s.height * 0.16
    // iOS 内蔵の LCD 風フォント。消灯セグメント "888" を下に敷いて実機らしく見せる
    let font = Font.custom("DBLCDTempBlack", size: h)
    let digits = unit.formattedInteger(fromMetersPerSecond: speedMPS)
    return HStack(alignment: .lastTextBaseline, spacing: h * 0.2) {
      ZStack(alignment: .trailing) {
        Text(verbatim: "888").foregroundStyle(segment.opacity(0.15))
        Text(digits).foregroundStyle(segment)
      }
      .font(font)
      .padding(.horizontal, h * 0.15)
      .background(Color(red: 0.22, green: 0.05, blue: 0.03))
      Text(unit.symbol)
        .font(.system(size: h * 0.45, weight: .medium))
        .foregroundStyle(.white)
    }
  }
}

#Preview(traits: .landscapeLeft) {
  ShinkansenPanelView(speedMPS: 285 / 3.6, unit: .kmh)
    .ignoresSafeArea()
}

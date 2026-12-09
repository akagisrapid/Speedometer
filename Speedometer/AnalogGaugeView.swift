import SwiftUI

/// 1 つの描画エンジンで全乗り物のアナログ速度計を描く。
/// 見た目の差はすべて GaugeTheme / GaugeScale の値で表現する。
struct AnalogGaugeView: View {

  /// 現在速度 [m/s]
  let speedMPS: Double
  let unit: SpeedUnit
  let profile: VehicleProfile

  /// 記録中のピーク位置に細いマーカーを出す [m/s]（nil で非表示）
  var peakMPS: Double?

  /// 中央に出すキャプション（乗り物名など）
  var caption: String?

  /// 測位ロスト時に文字盤を減光する
  var isStale: Bool = false

  /// 中央のデジタル数値を出すか（時代の計器では実物どおり針だけにする）
  var showsReadout: Bool = true

  private var theme: GaugeTheme { profile.theme }
  private var scale: GaugeScale { profile.scale(for: unit) }

  private var displayValue: Double {
    unit.value(fromMetersPerSecond: speedMPS)
  }

  var body: some View {
    GeometryReader { geo in
      let side = min(geo.size.width, geo.size.height)
      ZStack {
        Canvas { context, size in
          draw(in: context, size: size)
        }
        needle(side: side)
        if showsReadout { readout(side: side) }
      }
      .frame(width: side, height: side)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .opacity(isStale ? 0.45 : 1.0)
      .animation(.easeInOut(duration: 0.3), value: isStale)
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityElement()
    .accessibilityLabel(Text(profile.vehicle.displayName))
    .accessibilityValue(
      Text("\(unit.formattedInteger(fromMetersPerSecond: speedMPS)) \(unit.accessibleName)")
    )
  }

  // MARK: 角度計算

  private func angle(for value: Double) -> Angle {
    let t = min(max(value / scale.maxValue, 0), 1)
    return .degrees(theme.startAngle.degrees + theme.sweepAngle.degrees * t)
  }

  private func point(center: CGPoint, radius: Double, angle: Angle) -> CGPoint {
    CGPoint(
      x: center.x + radius * cos(angle.radians),
      y: center.y + radius * sin(angle.radians))
  }

  // MARK: 文字盤

  private func draw(in context: GraphicsContext, size: CGSize) {
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    let radius = min(size.width, size.height) / 2 - 2

    // 文字盤
    let faceRect = CGRect(
      x: center.x - radius, y: center.y - radius,
      width: radius * 2, height: radius * 2)
    context.fill(Path(ellipseIn: faceRect), with: .color(theme.faceColor))
    context.stroke(
      Path(ellipseIn: faceRect),
      with: .color(theme.rimColor),
      lineWidth: max(2, radius * 0.03))

    // レッドゾーン円弧
    if let redFrom = scale.redlineFrom {
      var arc = Path()
      arc.addArc(
        center: center,
        radius: radius * 0.90,
        startAngle: angle(for: redFrom),
        endAngle: angle(for: scale.maxValue),
        clockwise: false)
      context.stroke(
        arc,
        with: .color(theme.redlineColor),
        style: StrokeStyle(lineWidth: radius * 0.055, lineCap: .butt))
    }

    // 副目盛り
    var minor = Path()
    var v = 0.0
    while v <= scale.maxValue + 0.001 {
      if v.truncatingRemainder(dividingBy: scale.majorTick) > 0.001 {
        let a = angle(for: v)
        minor.move(to: point(center: center, radius: radius * 0.86, angle: a))
        minor.addLine(to: point(center: center, radius: radius * 0.94, angle: a))
      }
      v += scale.minorTick
    }
    context.stroke(
      minor,
      with: .color(theme.minorTickColor),
      style: StrokeStyle(lineWidth: max(1, radius * 0.010), lineCap: .round))

    // 主目盛り＋数字
    var major = Path()
    v = 0.0
    while v <= scale.maxValue + 0.001 {
      let a = angle(for: v)
      major.move(to: point(center: center, radius: radius * 0.80, angle: a))
      major.addLine(to: point(center: center, radius: radius * 0.94, angle: a))

      let labelPoint = point(center: center, radius: radius * 0.68, angle: a)
      let text = Text(v.formatted(.number.precision(.fractionLength(0))))
        .font(theme.labelFont)
        .foregroundStyle(theme.labelColor)
      context.draw(context.resolve(text), at: labelPoint, anchor: .center)

      v += scale.majorTick
    }
    context.stroke(
      major,
      with: .color(theme.tickColor),
      style: StrokeStyle(lineWidth: max(2, radius * 0.020), lineCap: .round))

    // ピークマーカー
    if let peakMPS {
      let peakValue = unit.value(fromMetersPerSecond: peakMPS)
      if peakValue > 0 {
        let a = angle(for: peakValue)
        var marker = Path()
        marker.move(to: point(center: center, radius: radius * 0.78, angle: a))
        marker.addLine(to: point(center: center, radius: radius * 0.96, angle: a))
        context.stroke(
          marker,
          with: .color(theme.accentColor.opacity(0.85)),
          style: StrokeStyle(
            lineWidth: max(2, radius * 0.016),
            lineCap: .round, dash: [radius * 0.03]))
      }
    }

    // 単位表記
    let unitText = Text(unit.symbol)
      .font(theme.labelFont)
      .foregroundStyle(theme.labelColor.opacity(0.75))
    context.draw(
      context.resolve(unitText),
      at: CGPoint(x: center.x, y: center.y + radius * 0.40),
      anchor: .center)
  }

  // MARK: 針

  /// 止まっているときは 0 の少し手前で休ませ、「0」の数字を隠さない（実車のストッパーピンと同じ）
  private var needleAngle: Angle {
    displayValue > 0 ? angle(for: displayValue) : theme.startAngle - .degrees(8)
  }

  private func needle(side: Double) -> some View {
    let radius = side / 2 - 2
    let length = radius * 0.86
    let tail = radius * theme.needleTailRatio
    let width = max(2.5, radius * theme.needleWidthRatio)

    return ZStack {
      Capsule()
        .fill(theme.needleColor)
        .frame(width: width, height: length + tail)
        // Capsule は縦長なので、中心を回転軸に合わせて上へずらす
        .offset(y: -(length - tail) / 2)
        .rotationEffect(needleAngle + .degrees(90))

      Circle()
        .fill(theme.needleColor)
        .frame(width: radius * 0.10, height: radius * 0.10)
      Circle()
        .fill(theme.faceColor)
        .frame(width: radius * 0.045, height: radius * 0.045)
    }
    // 重い針ほど response を大きく。乗り物ごとの質感差はここで出る
    .animation(
      .interpolatingSpring(
        duration: profile.needleResponse,
        bounce: 0.18),
      value: displayValue)
  }

  // MARK: 中央のデジタル併記

  /// 数値は中心より上、乗り物名は中心より下（単位の上）に置き、
  /// 針の根元側（tail）が届く範囲から外す
  private func readout(side: Double) -> some View {
    ZStack {
      Text(unit.formattedInteger(fromMetersPerSecond: speedMPS))
        .font(.system(size: side * 0.16, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(theme.labelColor)
        .contentTransition(.numericText())
        .offset(y: -side * 0.17)
      if let caption {
        Text(caption)
          .font(.system(size: side * 0.045, weight: .medium))
          .foregroundStyle(theme.labelColor.opacity(0.6))
          .offset(y: side * 0.12)
      }
    }
    .animation(.easeOut(duration: 0.25), value: speedMPS)
  }
}

// MARK: - デジタル表示

struct DigitalGaugeView: View {
  let speedMPS: Double
  let unit: SpeedUnit
  let profile: VehicleProfile
  var isStale: Bool = false

  var body: some View {
    VStack(spacing: 4) {
      Text(unit.formattedInteger(fromMetersPerSecond: speedMPS))
        .font(profile.theme.readoutFont)
        .monospacedDigit()
        // 3 桁（新幹線など）で枠に収まらないときだけ縮める
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 16)
        .contentTransition(.numericText())
        .foregroundStyle(profile.theme.accentColor)
      Text(unit.symbol)
        .font(.system(size: 32, weight: .medium, design: .rounded))
        .foregroundStyle(profile.theme.labelColor.opacity(0.7))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(profile.theme.faceColor, in: RoundedRectangle(cornerRadius: 28))
    .opacity(isStale ? 0.45 : 1.0)
    .animation(.easeOut(duration: 0.25), value: speedMPS)
  }
}

// MARK: - 8 セグ表示

/// 7 セグメント LED 風の数字表示。消灯セグメント "888" を下に敷いて実物らしく見せる。
/// 色は乗り物のアクセント色。白い文字盤の乗り物でも LED らしく黒い枠に出す
struct SegmentGaugeView: View {
  let speedMPS: Double
  let unit: SpeedUnit
  let profile: VehicleProfile
  var isStale: Bool = false

  var body: some View {
    let digits = unit.formattedInteger(fromMetersPerSecond: speedMPS)
    GeometryReader { geo in
      let size = min(
        geo.size.width / SegmentDigits.width(of: digits, size: 1), geo.size.height * 0.6)
      VStack(alignment: .trailing, spacing: 8) {
        SegmentDigits(digits: digits, size: size, color: profile.theme.accentColor)
        Text(unit.symbol)
          .font(.system(size: 28, weight: .medium))
          .foregroundStyle(.white.opacity(0.7))
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(28)
    .background(Color(white: 0.05), in: RoundedRectangle(cornerRadius: 28))
    .opacity(isStale ? 0.45 : 1.0)
    .accessibilityElement()
    .accessibilityLabel(Text(profile.vehicle.displayName))
    .accessibilityValue(
      Text("\(unit.formattedInteger(fromMetersPerSecond: speedMPS)) \(unit.accessibleName)"))
  }
}

/// 7 セグの数字列。速度計の 8 セグ表示・シェア画像・運転台で共用する。
/// フォントでなく棒を 1 本ずつ描く（内蔵の LCD フォントは「8」の中の棒が短く「0」に見えるため）。
/// 消灯している棒も薄く描いて実物らしく見せる
struct SegmentDigits: View {
  let digits: String
  /// フォントサイズ相当 [pt]（以前の LCD フォントと同じ大きさに見えるよう、数字の高さはこの 0.82 倍）
  let size: CGFloat
  let color: Color
  /// 最低桁数。足りない上位桁は消灯の "8" で埋める
  var minCells = 3

  /// 1 桁の幅（size に対する比。桁間の隙間を含む）
  private static let cellRatio: CGFloat = 0.66
  /// 数字の高さ（size に対する比）
  private static let heightRatio: CGFloat = 0.82
  /// 右上へ傾ける量（数字の高さに対する比）
  private static let slant: CGFloat = 0.1

  /// 点灯する棒。a 上・b 右上・c 右下・d 下・e 左下・f 左上・g 中
  private static let lit: [Character: Set<Int>] = [
    "0": [0, 1, 2, 3, 4, 5], "1": [1, 2], "2": [0, 1, 3, 4, 6], "3": [0, 1, 2, 3, 6],
    "4": [1, 2, 5, 6], "5": [0, 2, 3, 5, 6], "6": [0, 2, 3, 4, 5, 6], "7": [0, 1, 2],
    "8": [0, 1, 2, 3, 4, 5, 6], "9": [0, 1, 2, 3, 5, 6], "-": [6],
  ]

  /// 指定サイズで描いたときの全体の幅
  static func width(of digits: String, size: CGFloat, minCells: Int = 3) -> CGFloat {
    cellRatio * size * CGFloat(max(minCells, digits.count))
  }

  var body: some View {
    let chars = Array(digits)
    // 左を空き桁で埋めて右詰めにする
    let padded = Array(repeating: Character(" "), count: max(0, minCells - chars.count)) + chars
    Canvas { ctx, _ in
      var on = Path()
      var off = Path()
      for (i, ch) in padded.enumerated() {
        let litSet = Self.lit[ch] ?? []
        for (n, seg) in Self.segments(cellX: CGFloat(i) * Self.cellRatio * size, size: size)
          .enumerated()
        {
          if litSet.contains(n) { on.addPath(seg) } else { off.addPath(seg) }
        }
      }
      ctx.fill(off, with: .color(color.opacity(0.12)))
      ctx.drawLayer { layer in
        layer.addFilter(.shadow(color: color.opacity(0.6), radius: size * 0.04))
        layer.fill(on, with: .color(color))
      }
    }
    .frame(
      width: Self.width(of: digits, size: size, minCells: minCells),
      height: Self.heightRatio * size)
  }

  /// 1 桁ぶんの 7 本の棒（a〜g の順）。両端を尖らせた六角形で、全体を右上へ傾ける
  private static func segments(cellX: CGFloat, size: CGFloat) -> [Path] {
    let w = cellRatio * size
    let h = heightRatio * size
    let gx = cellX + w * 0.02
    let gw = w * 0.8
    let t = gw * 0.2  // 棒の太さ
    let g = t * 0.12  // 棒どうしの隙間
    let left = gx + t / 2
    let right = gx + gw - t / 2
    let top = t / 2
    let mid = h / 2
    let bottom = h - t / 2

    func horizontal(_ y: CGFloat) -> Path {
      let x1 = left + g
      let x2 = right - g
      return Path { p in
        p.move(to: CGPoint(x: x1, y: y))
        p.addLine(to: CGPoint(x: x1 + t / 2, y: y - t / 2))
        p.addLine(to: CGPoint(x: x2 - t / 2, y: y - t / 2))
        p.addLine(to: CGPoint(x: x2, y: y))
        p.addLine(to: CGPoint(x: x2 - t / 2, y: y + t / 2))
        p.addLine(to: CGPoint(x: x1 + t / 2, y: y + t / 2))
        p.closeSubpath()
      }
    }
    func vertical(_ x: CGFloat, _ y1: CGFloat, _ y2: CGFloat) -> Path {
      let a = y1 + g
      let b = y2 - g
      return Path { p in
        p.move(to: CGPoint(x: x, y: a))
        p.addLine(to: CGPoint(x: x + t / 2, y: a + t / 2))
        p.addLine(to: CGPoint(x: x + t / 2, y: b - t / 2))
        p.addLine(to: CGPoint(x: x, y: b))
        p.addLine(to: CGPoint(x: x - t / 2, y: b - t / 2))
        p.addLine(to: CGPoint(x: x - t / 2, y: a + t / 2))
        p.closeSubpath()
      }
    }
    // 下端を基準に、上ほど右へずらす
    let skew = CGAffineTransform(a: 1, b: 0, c: -slant, d: 1, tx: slant * h, ty: 0)
    return [
      horizontal(top), vertical(right, top, mid), vertical(right, mid, bottom),
      horizontal(bottom), vertical(left, mid, bottom), vertical(left, top, mid),
      horizontal(mid),
    ].map { $0.applying(skew) }
  }
}

#Preview("8セグ") {
  SegmentGaugeView(speedMPS: 88 / 3.6, unit: .kmh, profile: .car)
    .frame(height: 320)
    .padding()
}

#Preview("新幹線") {
  AnalogGaugeView(
    speedMPS: 320 / 3.6,
    unit: .kmh,
    profile: .shinkansen,
    peakMPS: 350 / 3.6,
    caption: "のぞみ"
  )
  .padding()
  .background(.black)
}

#Preview("平成（車）") {
  AnalogGaugeView(speedMPS: 100 / 3.6, unit: .kmh, profile: .heiseiCar, showsReadout: false)
    .padding()
}

#Preview("在来線 mph") {
  AnalogGaugeView(speedMPS: 90 / 3.6, unit: .mph, profile: .train)
    .padding()
    .background(.black)
}

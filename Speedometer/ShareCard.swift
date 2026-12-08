import MapKit
import PhotosUI
import SwiftUI
import UIKit

/// シェアする速度の種類。現在速度か、記録の最高・平均・走行平均
enum ShareValue: Hashable, Identifiable {
  case current
  case summary(SummaryMetric)

  static let all: [ShareValue] = [.current] + SummaryMetric.allCases.map { .summary($0) }

  var id: Self { self }

  var displayName: String {
    switch self {
    case .current: String(localized: "現在速度")
    case .summary(let metric): metric.displayName
    }
  }
}

/// シェアする内容を確定させたスナップショット。
/// シェアボタンを押した瞬間に生成し、以降 GPS が動いても値は変わらない。
/// どの値を載せるかと背景画像だけはシェア画面で選び直せる。
struct ShareSnapshot: Identifiable {
  let id = UUID()
  let vehicle: Vehicle
  let unit: SpeedUnit
  /// 押した瞬間の速度。記録結果・記録詳細からのシェアでは nil
  let currentSpeedMPS: Double?
  /// 記録区間の集計。記録中に速度計からシェアした場合は押した時点までの値
  let summary: SessionSummary?
  var value: ShareValue
  var photo: UIImage?
  /// 写真がないときの背景色。nil なら乗り物の色のグラデーション
  var backgroundColor: Color? = nil
  /// シェア画面で入力するひとこと（列車名・区間など）。画像と本文の先頭に入る
  var caption: String = ""
  let capturedAt: Date
  /// 走った経路。記録結果・記録詳細からのシェアで経路を描くのに使う
  var track: [CLLocationCoordinate2D] = []
  /// 経路と地形の輪郭の画像。シェア画面で経路を入れるときに作る
  var mapImage: UIImage?

  /// このスナップショットで選べる値
  var availableValues: [ShareValue] {
    ShareValue.all.filter {
      switch $0 {
      case .current: currentSpeedMPS != nil
      case .summary: summary != nil
      }
    }
  }

  var speedMPS: Double {
    switch value {
    case .current: currentSpeedMPS ?? 0
    case .summary(let metric): summary.map(metric.value(from:)) ?? 0
    }
  }

  var headline: String { value.displayName }

  /// ランカーブを画像に入れられるか
  var hasRunCurve: Bool {
    vehicle.showsRunCurve && (summary?.runCurve.count ?? 0) > 1
  }

  /// SNS 本文の下書き
  var shareText: String {
    let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? speedLine : trimmed + "\n" + speedLine
  }

  private var speedLine: String {
    let speed = unit.formattedWithSymbol(fromMetersPerSecond: speedMPS)
    guard let summary else {
      return String(localized: "\(vehicle.displayName) \(speed)")
    }
    let distance = unit.formattedDistance(meters: summary.distance)
    let duration = Duration.seconds(summary.elapsed)
      .formatted(.time(pattern: .hourMinuteSecond))
    return String(
      localized: "\(vehicle.displayName) \(headline) \(speed) / \(distance) / \(duration)")
  }
}

// MARK: - レイアウト

/// シェア画像のデザイン候補。シェア画面で横スワイプして選ぶ
/// 先頭が既定。保存値が無くなった候補（旧 classic）を指していたら既定に戻る
enum ShareLayout: String, CaseIterable, Identifiable {
  /// 写真を主役に、計器は右下に小さく
  case photo
  /// 写真が主役の数値を 8 セグにしたもの
  case photoSegment
  /// 計器を大きく
  case bigGauge
  /// 計器なしで数値だけ
  case number
  /// 数字だけを 8 セグにしたもの
  case numberSegment

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .bigGauge: String(localized: "大きな計器")
    case .photo: String(localized: "写真が主役")
    case .photoSegment: String(localized: "写真が主役（デジタル）")
    case .number: String(localized: "数字だけ")
    case .numberSegment: String(localized: "数字だけ（デジタル）")
    }
  }

  /// 速度の数値を 8 セグで描くか
  var usesSegment: Bool { self == .photoSegment || self == .numberSegment }
}

// MARK: - カード本体

struct ShareCardView: View {
  let snapshot: ShareSnapshot
  var layout: ShareLayout = .photo
  var showsRunCurve = false
  var showsMap = false

  private var curveVisible: Bool { showsRunCurve && snapshot.hasRunCurve }
  private var map: UIImage? { showsMap ? snapshot.mapImage : nil }
  private var extrasVisible: Bool { curveVisible || map != nil }

  /// Instagram / X 兼用の 4:5
  static let size = CGSize(width: 1080, height: 1350)

  private var profile: VehicleProfile {
    .profile(for: snapshot.vehicle)
  }

  var body: some View {
    ZStack {
      background
      content.padding(48)
    }
    .frame(width: Self.size.width, height: Self.size.height)
    .clipped()
  }

  // MARK: 背景

  private var background: some View {
    ZStack {
      if let photo = snapshot.photo {
        Image(uiImage: photo)
          .resizable()
          .scaledToFill()
          .frame(width: Self.size.width, height: Self.size.height)
          .clipped()
      } else if let color = snapshot.backgroundColor {
        color
      } else {
        // 白い文字盤の乗り物でも文字が読めるよう、写真がなければ暗い背景にする
        LinearGradient(
          colors: [profile.theme.accentColor.opacity(0.55), Color(white: 0.06)],
          startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .background(.black)
      }

      // 文字の可読性確保。計器を大きく出すときは全体を暗くする
      if layout == .bigGauge {
        Color.black.opacity(snapshot.photo == nil ? 0 : 0.35)
      } else {
        LinearGradient(
          colors: [.black.opacity(0.05), .black.opacity(0.75)],
          startPoint: .center, endPoint: .bottom
        )
      }
    }
  }

  // MARK: 配置

  @ViewBuilder
  private var content: some View {
    switch layout {
    case .bigGauge:
      VStack {
        header
        captionText(40).frame(maxWidth: .infinity, alignment: .leading)
        Spacer()
        // 数値は計器の中央に出るので、別に大きく書かない
        gauge(extrasVisible ? 640 : 880, caption: snapshot.headline)
        Spacer()
        extras(240)
        chips.frame(maxWidth: .infinity, alignment: .leading)
      }

    case .photo, .photoSegment:
      VStack {
        Spacer()
        HStack(alignment: .bottom) {
          VStack(alignment: .leading, spacing: 6) {
            header.font(.system(size: 20, weight: .medium))
            captionText(36)
            headlineText
            speedText(110)
            chips
          }
          Spacer()
          gauge(300)
        }
        extras(240)
      }

    case .number, .numberSegment:
      VStack(alignment: .leading, spacing: 6) {
        Spacer()
        header
        captionText(44)
        headlineText
        speedText(260)
        chips
        extras(300)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // MARK: 部品

  private var header: some View {
    HStack(spacing: 8) {
      Image(systemName: snapshot.vehicle.symbolName)
      Text(snapshot.vehicle.displayName)
      if layout != .photo && layout != .photoSegment { Spacer() }
      Text(snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened))
    }
    .font(.system(size: 22, weight: .medium))
    .foregroundStyle(.white.opacity(0.9))
    .shadow(radius: 4)
  }

  /// 計器の目盛り数字は固定ポイントなので、画面と同じ大きさで描いてから拡大し、
  /// 速度計タブで見るのと同じ比率にする
  private func gauge(_ side: CGFloat, caption: String? = nil) -> some View {
    let base: CGFloat = 340
    return AnalogGaugeView(
      speedMPS: snapshot.speedMPS,
      unit: snapshot.unit,
      profile: profile,
      caption: caption
    )
    .frame(width: base, height: base)
    .scaleEffect(side / base)
    .frame(width: side, height: side)
    .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
  }

  /// 経路とランカーブ。背景が透ける薄い暗幕に並べて載せる
  @ViewBuilder
  private func extras(_ height: CGFloat) -> some View {
    if extrasVisible {
      HStack(spacing: 24) {
        if let map {
          Image(uiImage: map)
            .resizable()
            .scaledToFill()
            .frame(width: height, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        if curveVisible, let summary = snapshot.summary {
          RunCurveView(
            points: summary.runCurve, unit: snapshot.unit,
            color: profile.theme.accentColor, foreground: .white.opacity(0.8), fontSize: 22,
            showsAxes: false
          )
          .frame(height: height)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(24)
      .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 24))
      .padding(.top, 16)
    }
  }

  /// 入力されたひとこと。空なら何も出さない
  @ViewBuilder
  private func captionText(_ size: CGFloat) -> some View {
    let text = snapshot.caption.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.isEmpty {
      Text(text)
        .font(.system(size: size, weight: .bold))
        .foregroundStyle(.white)
        .lineLimit(2)
        .shadow(radius: 6)
    }
  }

  private var headlineText: some View {
    Text(snapshot.headline)
      .font(.system(size: 26, weight: .semibold))
      .foregroundStyle(.white.opacity(0.8))
      .shadow(radius: 6)
  }

  private func speedText(_ size: CGFloat) -> some View {
    let digits = snapshot.unit.formattedInteger(fromMetersPerSecond: snapshot.speedMPS)
    return HStack(alignment: .lastTextBaseline, spacing: 10) {
      if layout.usesSegment {
        SegmentDigits(digits: digits, size: size, color: profile.theme.accentColor)
      } else {
        Text(digits)
          .font(.system(size: size, weight: .bold, design: .rounded))
          .monospacedDigit()
      }
      Text(snapshot.unit.symbol)
        .font(.system(size: size * 0.34, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.85))
    }
    .foregroundStyle(.white)
    .shadow(radius: 6)
  }

  @ViewBuilder
  private var chips: some View {
    if let summary = snapshot.summary {
      HStack(spacing: 20) {
        metricChip(
          label: String(localized: "距離"),
          value: snapshot.unit.formattedDistance(meters: summary.distance))
        metricChip(
          label: String(localized: "時間"),
          value: Duration.seconds(summary.elapsed)
            .formatted(.time(pattern: .hourMinuteSecond)))
        if !summary.isReliable {
          metricChip(
            label: String(localized: "測位"),
            value: String(localized: "欠損あり"))
        }
      }
      .shadow(radius: 6)
    }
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

// MARK: - シェア画面（背景画像とデザインを選ぶ）

struct ShareComposerSheet: View {
  @State var snapshot: ShareSnapshot
  @AppStorage("shareLayout") private var layout: ShareLayout = .photo
  @AppStorage("shareRunCurve") private var showsRunCurve = false
  @AppStorage("shareMap") private var showsMap = false
  @State private var photoItem: PhotosPickerItem?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {
        TabView(selection: $layout) {
          ForEach(ShareLayout.allCases) { layout in
            preview(layout)
              .padding(.horizontal, 24)
              .padding(.bottom, 44)  // ページの点と重ならないように
              .tag(layout)
          }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))

        Text(layout.displayName)
          .font(.headline)

        TextField(String(localized: "ひとこと（列車名・区間など）"), text: $snapshot.caption)
          .textFieldStyle(.roundedBorder)
          .submitLabel(.done)
          .padding(.horizontal)

        if snapshot.hasRunCurve {
          Toggle(String(localized: "ランカーブを入れる"), isOn: $showsRunCurve)
            .padding(.horizontal)
        }

        if snapshot.track.count > 1 {
          VStack(alignment: .leading, spacing: 2) {
            Toggle(String(localized: "経路を入れる"), isOn: $showsMap)
            Text(String(localized: "海や川の輪郭も写ります"))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal)
        }

        if snapshot.availableValues.count > 1 {
          Picker(String(localized: "シェアする値"), selection: $snapshot.value) {
            ForEach(snapshot.availableValues) { Text($0.displayName).tag($0) }
          }
          .pickerStyle(.segmented)
          .padding(.horizontal)
        }

        HStack(spacing: 12) {
          PhotosPicker(selection: $photoItem, matching: .images) {
            Label(String(localized: "背景の画像"), systemImage: "photo")
              .frame(maxWidth: .infinity)
          }
          if snapshot.photo != nil {
            Button(role: .destructive) {
              snapshot.photo = nil
              photoItem = nil
            } label: {
              Label(String(localized: "外す"), systemImage: "xmark")
            }
          } else {
            // 写真がないときだけ背景色を選べる
            ColorPicker(
              String(localized: "背景色"), selection: backgroundColor, supportsOpacity: false
            )
            .labelsHidden()
            if snapshot.backgroundColor != nil {
              Button {
                snapshot.backgroundColor = nil
              } label: {
                Label(String(localized: "標準の背景"), systemImage: "arrow.counterclockwise")
                  .labelStyle(.iconOnly)
              }
            }
          }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal)

        Button {
          if let url = ShareCardRenderer.render(
            snapshot, layout: layout, showsRunCurve: showsRunCurve, showsMap: showsMap)
          {
            presentShareSheet(url: url, text: snapshot.shareText)
          }
        } label: {
          Label(String(localized: "シェア"), systemImage: "square.and.arrow.up")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.horizontal)
      }
      .padding(.bottom)
      .navigationTitle(String(localized: "シェア"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(String(localized: "閉じる")) { dismiss() }
        }
      }
      .task(id: showsMap) {
        // 地図のスナップショットは ImageRenderer で描けないので、先に画像にしておく
        guard showsMap, snapshot.mapImage == nil else { return }
        snapshot.mapImage = await RouteMapRenderer.image(
          track: snapshot.track,
          color: UIColor(VehicleProfile.profile(for: snapshot.vehicle).theme.accentColor))
      }
      .onChange(of: photoItem) { _, item in
        Task { await loadPhoto(item) }
      }
    }
  }

  /// 未設定のときは乗り物の色から選び始める
  private var backgroundColor: Binding<Color> {
    Binding(
      get: {
        snapshot.backgroundColor
          ?? VehicleProfile.profile(for: snapshot.vehicle).theme.accentColor
      },
      set: { snapshot.backgroundColor = $0 }
    )
  }

  /// 1080pt のカードを置き場所に合わせて縮小表示する
  private func preview(_ layout: ShareLayout) -> some View {
    GeometryReader { geo in
      let size = ShareCardView.size
      let s = min(geo.size.width / size.width, geo.size.height / size.height)
      ShareCardView(
        snapshot: snapshot, layout: layout, showsRunCurve: showsRunCurve, showsMap: showsMap
      )
      .scaleEffect(s)
      .frame(width: size.width * s, height: size.height * s)
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .shadow(radius: 8)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func loadPhoto(_ item: PhotosPickerItem?) async {
    guard let item,
      let data = try? await item.loadTransferable(type: Data.self),
      let image = UIImage(data: data)
    else { return }
    // カードは 1080×1350。大きな写真のまま 4 枚のプレビューを描くと重いので縮める
    let ratio = min(1, 1600 / max(image.size.width, image.size.height))
    let target = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
    snapshot.photo = await image.byPreparingThumbnail(ofSize: target) ?? image
  }
}

// MARK: - 経路の線

enum RouteMapRenderer {
  /// 地形の輪郭線の不透明度
  static let outlineOpacity: CGFloat = 0.35

  /// 経路を乗り物の色で光らせて描き、下に海・川・湖の輪郭線だけを薄く敷く。
  /// 道路や地名は入れない（地図をそのまま載せると経路が埋もれるため）
  @MainActor
  static func image(
    track: [CLLocationCoordinate2D], color: UIColor, side: CGFloat = 320
  ) async -> UIImage? {
    guard track.count > 1 else { return nil }
    // 経路が収まる正方形（周りに 12% の余白）
    let points = track.map { MKMapPoint($0) }
    let xs = points.map(\.x)
    let ys = points.map(\.y)
    let span = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!, 1) / 0.76
    let options = MKMapSnapshotter.Options()
    options.mapRect = MKMapRect(
      x: (xs.min()! + xs.max()!) / 2 - span / 2, y: (ys.min()! + ys.max()!) / 2 - span / 2,
      width: span, height: span)
    options.size = CGSize(width: side, height: side)
    // 水域の色で陸と見分けるので、色がはっきりしたライトモードで撮る
    options.traitCollection = UITraitCollection(userInterfaceStyle: .light)
    options.pointOfInterestFilter = .excludingAll
    let shot = try? await MKMapSnapshotter(options: options).start()

    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = false
    return UIGraphicsImageRenderer(size: options.size, format: format).image { ctx in
      if let shot, let outline = waterOutline(shot.image) {
        UIImage(cgImage: outline).draw(
          in: CGRect(origin: .zero, size: options.size), blendMode: .normal,
          alpha: outlineOpacity)
      }
      let path = UIBezierPath()
      for (i, p) in points.enumerated() {
        // 撮った範囲と同じ mapRect で座標を写す（地図が撮れなくても線は描ける）
        let pt = CGPoint(
          x: (p.x - options.mapRect.minX) / span * side,
          y: (p.y - options.mapRect.minY) / span * side)
        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
      }
      path.lineWidth = side / 40
      path.lineJoinStyle = .round
      path.lineCapStyle = .round
      ctx.cgContext.setShadow(offset: .zero, blur: side / 20, color: color.cgColor)
      color.setStroke()
      path.stroke()
    }
  }

  /// 縦横 radius ピクセルの範囲で、keep の値が 1 つでもあれば keep にする（膨張・収縮）
  private static func morph(_ a: [Bool], _ w: Int, _ h: Int, _ radius: Int, keep: Bool) -> [Bool] {
    var b = a
    for y in 0..<h {
      for x in 0..<w where a[y * w + x] != keep {
        let lo = max(0, x - radius)
        let hi = min(w - 1, x + radius)
        if (lo...hi).contains(where: { a[y * w + $0] == keep }) { b[y * w + x] = keep }
      }
    }
    var c = b
    for y in 0..<h {
      for x in 0..<w where b[y * w + x] != keep {
        let lo = max(0, y - radius)
        let hi = min(h - 1, y + radius)
        if (lo...hi).contains(where: { b[$0 * w + x] == keep }) { c[y * w + x] = keep }
      }
    }
    return c
  }

  /// minArea ピクセル未満の水域の塊を消す
  private static func removeSmallRegions(_ a: inout [Bool], _ w: Int, _ h: Int, minArea: Int) {
    var seen = [Bool](repeating: false, count: w * h)
    for start in 0..<(w * h) where a[start] && !seen[start] {
      var stack = [start]
      var region: [Int] = []
      seen[start] = true
      while let i = stack.popLast() {
        region.append(i)
        let x = i % w
        let neighbors = [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, i - w, i + w]
        for j in neighbors where j >= 0 && j < w * h && a[j] && !seen[j] {
          seen[j] = true
          stack.append(j)
        }
      }
      if region.count < minArea { for i in region { a[i] = false } }
    }
  }

  /// 地図画像から水域（青い所）を拾い、陸との境目だけを白い線にした画像を返す
  static func waterOutline(_ image: UIImage) -> CGImage? {
    guard let cg = image.cgImage else { return nil }
    // 画面の倍率のままだと画素が多く重いので、1 倍に落として処理する
    let w = Int(image.size.width)
    let h = Int(image.size.height)
    let space = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = px.withUnsafeMutableBytes { buf -> Bool in
      guard
        let c = CGContext(
          data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: space, bitmapInfo: info)
      else { return false }
      c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drawn else { return nil }

    // ponytail: 色の閾値で水域を判定している。MapKit の配色が変わったら見直す。
    // 水は (150, 220, 248) 前後の明るい水色。道路の青紫・鉄道の濃い青は外れる
    var water = (0..<(w * h)).map { i in
      let r = Int(px[i * 4])
      let g = Int(px[i * 4 + 1])
      let b = Int(px[i * 4 + 2])
      return b > 230 && g > 200 && (120..<185).contains(r)
    }
    // 橋や地名の文字で水域が切れるので塞ぎ、アイコンなどの小さな塊は捨てる
    let radius = max(1, w / 160)
    water = morph(water, w, h, radius, keep: true)
    water = morph(water, w, h, radius, keep: false)
    removeSmallRegions(&water, w, h, minArea: w * h / 500)
    // 境目から d ピクセル以内を線にする（線の太さ）
    let d = max(1, w / 320)
    var out = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<(h - d) {
      for x in 0..<(w - d) {
        let i = y * w + x
        if water[i] != water[i + d] || water[i] != water[i + d * w] {
          out.replaceSubrange((i * 4)..<(i * 4 + 4), with: [255, 255, 255, 255])
        }
      }
    }
    guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
    return CGImage(
      width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
      space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
      shouldInterpolate: true, intent: .defaultIntent)
  }
}

// MARK: - 書き出し

enum ShareCardRenderer {

  /// カードを PNG として一時ファイルに書き出し、その URL を返す。
  /// ShareLink には Image ではなくファイル URL を渡したほうが
  /// 連携先アプリでの扱いが安定する。
  @MainActor
  static func render(
    _ snapshot: ShareSnapshot, layout: ShareLayout, showsRunCurve: Bool, showsMap: Bool
  ) -> URL? {
    let renderer = ImageRenderer(
      content: ShareCardView(
        snapshot: snapshot, layout: layout, showsRunCurve: showsRunCurve, showsMap: showsMap))
    renderer.scale = 1.0  // すでに 1080pt で組んでいるので等倍でよい
    renderer.isOpaque = true

    guard let image = renderer.uiImage,
      let data = image.pngData()
    else { return nil }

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

#Preview("シェア画面") {
  ShareComposerSheet(
    snapshot: ShareSnapshot(
      vehicle: .shinkansen, unit: .kmh, currentSpeedMPS: 285 / 3.6,
      summary: SessionSummary(
        vehicle: .shinkansen, startedAt: .now.addingTimeInterval(-3600), endedAt: .now,
        maxSpeed: 320 / 3.6, distance: 250_000, elapsed: 3600, movingDuration: 3400,
        dropoutDuration: 0),
      value: .current, photo: nil, capturedAt: .now))
}

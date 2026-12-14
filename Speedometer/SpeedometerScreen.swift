import SwiftData
import SwiftUI

enum GaugeStyle: String, CaseIterable, Identifiable {
  case analog, digital
  /// 7 セグメント LED 風の数字。全乗り物
  case segment
  /// 実物の運転台を模した計器。横向き・専用 View がある乗り物だけ
  case cab
  /// 平成の日本車風の白文字盤。車だけ
  case heisei
  var id: String { rawValue }
  var displayName: String {
    switch self {
    case .analog: String(localized: "アナログ")
    case .digital: String(localized: "シンプル")
    case .segment: String(localized: "デジタル")
    case .cab: String(localized: "運転台")
    case .heisei: String(localized: "平成")
    }
  }
}

struct SpeedometerScreen: View {

  @Environment(\.modelContext) private var modelContext
  @Environment(\.scenePhase) private var scenePhase
  /// iPhone 横向きで .compact になる
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  /// 横長の画面（iPhone の横向き、Duo を開いたとき、iPad の横向き）は左右 2 列にする
  @State private var isWide = false

  @State private var tracker = SpeedTracker()
  @AppStorage("lastVehicle") private var vehicle: Vehicle = .car
  /// 選んだ着せ替えは次に開いたときも使う
  @AppStorage("gaugeStyle") private var gaugeStyle: GaugeStyle = .analog

  @AppStorage("speedUnit") private var unitRaw: String = SpeedUnit.deviceDefault.rawValue
  private var unit: SpeedUnit { SpeedUnit(rawValue: unitRaw) ?? .kmh }
  @AppStorage("accelerationUnit") private var accelerationUnit: AccelerationUnit = .perSecond

  @State private var finishedSummary: SessionSummary?
  /// 直前に保存した記録。記録結果シートでメモを書き込む先
  @State private var finishedRecord: SpeedRecord?
  @State private var selectedMetric: SummaryMetric = .maxSpeed

  /// シェア画面に渡すスナップショット（ボタンを押した瞬間の値）
  @State private var composing: ShareSnapshot?

  private var profile: VehicleProfile { .profile(for: vehicle) }
  private var isRecording: Bool { tracker.session != nil }

  /// 走行中は誤操作を避けるためシェア導線を伏せる（歩行程度まで）。鉄道は乗客なので伏せない。
  /// 測位ロスト中の速度は最後の値が残っているだけなので走行中とみなさない（地下駅・トンネルで停車中）
  private var isMoving: Bool { !isLost && tracker.speed > 2.5 }

  private var isLost: Bool { tracker.fixState == .lost }

  /// ロスト中は現在速度を出せないので、記録中（集計値がある）ときだけシェアできる
  private var canShare: Bool { (!isMoving || vehicle.isPassenger) && (!isLost || isRecording) }

  /// 運転台風は横向きの新幹線だけ、時代の計器はその乗り物だけで選べる
  private func isAvailable(_ style: GaugeStyle) -> Bool {
    switch style {
    case .analog, .digital, .segment: true
    case .cab: vehicle == .shinkansen && verticalSizeClass == .compact
    case .heisei: vehicle == .car
    }
  }

  /// 選べない状況の着せ替えが選ばれていたらアナログで表示する。
  /// 選択自体は残すので、向きや乗り物を戻せば元に戻る
  private var effectiveStyle: Binding<GaugeStyle> {
    Binding(
      get: { isAvailable(gaugeStyle) ? gaugeStyle : .analog },
      set: { gaugeStyle = $0 }
    )
  }

  var body: some View {
    NavigationStack {
      if effectiveStyle.wrappedValue == .cab {
        cabScreen
      } else {
        portraitContent
      }
    }
    // finishedRecord は body で読まれないため、キャプチャしないと起動後最初のシートで nil のままになる
    .sheet(item: $finishedSummary) { [finishedRecord] summary in
      SessionResultSheet(
        summary: summary,
        record: finishedRecord,
        unit: unit,
        selectedMetric: $selectedMetric
      )
    }
    .sheet(item: $composing) { ShareComposerSheet(snapshot: $0) }
    .onAppear {
      tracker.profile = profile
      tracker.start()
      // 速度計を見ている間は画面を消さない。記録・設定タブに移ったら戻す
      UIApplication.shared.isIdleTimerDisabled = true
    }
    .onDisappear {
      UIApplication.shared.isIdleTimerDisabled = false
    }
    .onChange(of: vehicle) { _, new in
      tracker.profile = .profile(for: new)
    }
    // 後ろに回る前に途中経過を書いておく（そのまま終了されても記録が残る）
    .onChange(of: scenePhase) { _, phase in
      if phase != .active { tracker.session?.saveCheckpoint() }
    }
  }

  private var portraitContent: some View {
    Group {
      if isWide {
        // 横長：左に速度計、右に状態と操作
        // 計器の種類に関係なく左右を半分ずつにする（右カラムの幅を揃える）
        HStack(spacing: 16) {
          gauge
            .frame(maxWidth: .infinity)
          // 記録中は集計パネルが増えるので、詰めないと高さを超えて計器がタブバーに重なる
          VStack(spacing: 8) {
            gaugeStylePicker
              .pickerStyle(.segmented)
              .padding(.horizontal)
            statusBar
            // 集計パネルは記録前も枠を出しておき、列を上下中央に寄せる（記録開始でボタンが動かない）
            liveSessionPanel(tracker.session)
            controls
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      } else {
        // 操作は親指の届く下に置き、計器は残りの高さの中央に置く（縦長の画面で間が空かないように）
        VStack(spacing: 16) {
          statusBar
          Spacer(minLength: 0)
          gauge
          if let session = tracker.session {
            liveSessionPanel(session)
          }
          Spacer(minLength: 0)
          controls
        }
      }
    }
    .padding(.bottom)
    .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isWide = $0 }
    .background(Color(.systemBackground))
    .navigationTitle(String(localized: "速度計"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbarContent }
  }

  // MARK: 運転台（全画面）

  /// 運転台風は計器を全画面に出し、操作は左上に小さくまとめる
  private var cabScreen: some View {
    ShinkansenPanelView(
      speedMPS: tracker.speed,
      unit: unit,
      isStale: tracker.fixState == .lost
    )
    // 左上は ATC 表示灯より上で空いているので操作をまとめる
    .overlay(alignment: .topLeading) {
      cabControls
        .padding(.leading, 24)
        .padding(.top, 20)
    }
    // 枠線は外側にもはみ出すので、安全領域が画面端と同じ機種（SE など）でも枠が欠けないよう少し空ける
    .padding(8)
    // パネルはカメラ部分を避けて安全領域内に置き、余白は黒で埋める
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.black.ignoresSafeArea())
    .toolbar(.hidden, for: .navigationBar, .tabBar)
  }

  private var cabControls: some View {
    HStack(spacing: 12) {
      Menu {
        gaugeStylePicker
      } label: {
        Image(systemName: "paintpalette")
      }
      .accessibilityLabel(String(localized: "表示"))

      Menu {
        Picker(String(localized: "乗り物"), selection: $vehicle) {
          ForEach(Vehicle.allCases) { v in
            Label(v.displayName, systemImage: v.symbolName).tag(v)
          }
        }
      } label: {
        Image(systemName: vehicle.symbolName)
      }
      // 記録は開始時の乗り物で集計するので、記録中は変えさせない
      .disabled(isRecording)
      .accessibilityLabel(String(localized: "乗り物"))

      Button {
        toggleRecording()
      } label: {
        Image(systemName: isRecording ? "stop.circle.fill" : "record.circle")
          .foregroundStyle(isRecording ? .red : .white)
      }
      .accessibilityLabel(
        isRecording
          ? String(localized: "記録を終了")
          : String(localized: "記録を開始"))

      Button {
        shareInstant()
      } label: {
        Image(systemName: "square.and.arrow.up")
      }
      .disabled(!canShare)
      .accessibilityLabel(String(localized: "シェア"))
    }
    .font(.title3)
    .buttonStyle(.bordered)
    .buttonBorderShape(.circle)
    .tint(.white)
  }

  // MARK: 計器

  private var gauge: some View {
    Group {
      switch effectiveStyle.wrappedValue {
      case .analog:
        AnalogGaugeView(
          speedMPS: tracker.speed,
          unit: unit,
          profile: profile,
          peakMPS: tracker.session?.maxSpeed,
          caption: vehicle.displayName,
          isStale: tracker.fixState == .lost
        )
      case .segment:
        SegmentGaugeView(
          speedMPS: tracker.speed,
          unit: unit,
          profile: profile,
          isStale: tracker.fixState == .lost
        )
      case .digital:
        DigitalGaugeView(
          speedMPS: tracker.speed,
          unit: unit,
          profile: profile,
          isStale: tracker.fixState == .lost
        )
      case .heisei:
        // 実物どおり針だけ。180km/h を超えると針が張り付く
        AnalogGaugeView(
          speedMPS: tracker.speed,
          unit: unit,
          profile: .heiseiCar,
          isStale: tracker.fixState == .lost,
          showsReadout: false
        )
      case .cab:
        ShinkansenPanelView(
          speedMPS: tracker.speed,
          unit: unit,
          isStale: tracker.fixState == .lost
        )
      }
    }
    .padding(.horizontal)
  }

  // MARK: 状態表示

  @ViewBuilder
  private var statusBar: some View {
    switch tracker.fixState {
    case .notDetermined, .searching:
      Label(String(localized: "測位中…"), systemImage: "location.circle")
        .foregroundStyle(.secondary)
    case .denied:
      Label(String(localized: "位置情報の許可が必要です"), systemImage: "exclamationmark.triangle")
        .foregroundStyle(.orange)
    case .lost:
      Label(
        String(localized: "測位ロスト（トンネルなど）"), systemImage: "antenna.radiowaves.left.and.right.slash"
      )
      .foregroundStyle(.orange)
    case .tracking:
      // 主役は計器の速度なので、加速度と精度は控えめに 1 行で出す（測位中の表示と高さも揃う）
      HStack(spacing: 12) {
        Text(
          accelerationUnit.formatted(metersPerSecondSquared: tracker.acceleration, speedUnit: unit)
        )
        .monospacedDigit()
        .accessibilityLabel(String(localized: "加速度"))
        .accessibilityValue(
          accelerationUnit.formatted(metersPerSecondSquared: tracker.acceleration, speedUnit: unit))
        if let s = tracker.lastSample {
          Text(
            String(
              localized:
                "精度 ±\(unit.formattedWithSymbol(fromMetersPerSecond: s.speedAccuracy, fractionDigits: 1))"
            )
          )
          .monospacedDigit()
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
    }
  }

  // MARK: 記録中パネル

  /// 記録していないときは値を「–」にして薄く出す
  private func liveSessionPanel(_ session: RecordingSession?) -> some View {
    HStack(spacing: 24) {
      statChip(
        String(localized: "最高"),
        session.map { unit.formattedWithSymbol(fromMetersPerSecond: $0.maxSpeed) } ?? "–")
      statChip(
        String(localized: "距離"),
        session.map { unit.formattedDistance(meters: $0.distance) } ?? "–")
      statChip(
        String(localized: "時間"),
        session.map { Duration.seconds($0.elapsed).formatted(.time(pattern: .hourMinuteSecond)) }
          ?? "–")
    }
    .opacity(session == nil ? 0.4 : 1)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity)
    .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
    .padding(.horizontal)
  }

  private func statChip(_ label: String, _ value: String) -> some View {
    VStack(spacing: 2) {
      Text(label).font(.caption2).foregroundStyle(.secondary)
      Text(value).font(.system(.body, design: .rounded)).monospacedDigit().bold()
    }
  }

  // MARK: 操作

  private var controls: some View {
    VStack(spacing: 14) {
      Picker("", selection: $vehicle) {
        ForEach(Vehicle.allCases) { v in
          Label(v.displayName, systemImage: v.symbolName).tag(v)
        }
      }
      .pickerStyle(.segmented)
      // 記録は開始時の乗り物で集計するので、記録中は変えさせない
      .disabled(isRecording)
      .padding(.horizontal)

      HStack(spacing: 12) {
        Button {
          toggleRecording()
        } label: {
          Label(
            isRecording
              ? String(localized: "記録を終了")
              : String(localized: "記録を開始"),
            systemImage: isRecording ? "stop.circle.fill" : "record.circle"
          )
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(isRecording ? .red : profile.theme.accentColor)

        Button {
          shareInstant()
        } label: {
          Label(String(localized: "シェア"), systemImage: "square.and.arrow.up")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(!canShare)
      }
      // 狭い画面（SE の横向き）でも折り返して高さが揃わなくならないよう、1 行に収める
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .controlSize(.large)
      .padding(.horizontal)

      // 縦向きは出し入れでボタンがずれないよう場所を常に取る。横向きは高さが足りないので出さない
      if verticalSizeClass != .compact {
        Text(String(localized: "停車中のみシェアできます"))
          .font(.caption)
          .foregroundStyle(.secondary)
          .opacity(isMoving && !vehicle.isPassenger ? 1 : 0)
          .accessibilityHidden(!(isMoving && !vehicle.isPassenger))
      }
    }
  }

  private var gaugeStylePicker: some View {
    Picker(String(localized: "表示"), selection: effectiveStyle) {
      ForEach(GaugeStyle.allCases.filter(isAvailable)) {
        Text($0.displayName).tag($0)
      }
    }
  }

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    if isRecording {
      ToolbarItem(placement: .principal) {
        Label(String(localized: "記録中"), systemImage: "record.circle.fill")
          .labelStyle(.titleAndIcon)
          .font(.headline)
          .foregroundStyle(.red)
      }
    }
    // 横長では右カラムに出す
    if !isWide {
      ToolbarItem(placement: .topBarLeading) {
        gaugeStylePicker.pickerStyle(.menu)
      }
    }
  }

  // MARK: アクション

  private func toggleRecording() {
    if let session = tracker.session {
      let summary = session.summary()
      tracker.session = nil

      // 端末に保存する
      let track = TrackCodec.simplify(session.trackCoordinates)
      let record = SpeedRecord(summary: summary, track: track)
      modelContext.insert(record)
      try? modelContext.save()

      selectedMetric = .maxSpeed
      finishedRecord = record
      finishedSummary = summary
    } else {
      tracker.session = RecordingSession(vehicle: vehicle)
    }
  }

  private func shareInstant() {
    // 押した瞬間の値で固定する。記録中ならその時点までの集計も渡し、シェア画面で選べるようにする
    composing = ShareSnapshot(
      vehicle: vehicle,
      unit: unit,
      // ロスト中の速度は最後の値が残っているだけなので、現在速度としては出さない
      currentSpeedMPS: isLost ? nil : tracker.speed,
      summary: tracker.session?.summary(),
      value: isLost ? .summary(.maxSpeed) : .current,
      photo: nil,
      capturedAt: .now
    )
  }
}

// MARK: - 記録結果シート

struct SessionResultSheet: View {
  let summary: SessionSummary
  /// 保存済みの記録。メモはここに書き込む（公開はしない）
  let record: SpeedRecord?
  let unit: SpeedUnit
  @Binding var selectedMetric: SummaryMetric

  @Environment(\.dismiss) private var dismiss
  @Environment(\.modelContext) private var modelContext
  @State private var composing: ShareSnapshot?
  @FocusState private var editingNote: Bool
  /// シートの表示領域。キーボードでは縮めない（縮めると計器がつぶれる）
  @State private var viewport: CGSize = .zero
  /// 縦並びのとき計器以外が占める高さ
  @State private var otherHeight: CGFloat = 0

  private var isWide: Bool { viewport.width > viewport.height }

  /// 計器はスクロールせずに全部が収まる大きさにする。収まらないほど狭いときだけスクロールに任せる
  private var gaugeHeight: CGFloat {
    let room = isWide ? viewport.height - 32 : viewport.height - otherHeight
    return min(max(room, 160), 300)
  }

  var body: some View {
    NavigationStack {
      ScrollViewReader { proxy in
        ScrollView {
          Group {
            if isWide {
              // 横長：左に計器、右に値と操作
              HStack(spacing: 20) {
                gauge
                VStack(spacing: 16) { details }
              }
            } else {
              VStack(spacing: 20) {
                metricPicker
                gauge
                details
              }
            }
          }
          .padding()
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            otherHeight = $0 - gaugeHeight
          }
        }
        .background {
          Color.clear
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
            .ignoresSafeArea(.keyboard)
        }
        .scrollDismissesKeyboard(.interactively)
        // ScrollView は入力中の欄まで自動で寄せないので、キーボードが出たとき・回転で位置が変わったときに寄せる
        .onReceive(
          NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)
        ) { _ in
          guard editingNote else { return }
          withAnimation { proxy.scrollTo("note", anchor: .bottom) }
        }
      }
      .navigationTitle(String(localized: "記録結果"))
      .sheet(item: $composing) { ShareComposerSheet(snapshot: $0) }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(String(localized: "閉じる")) {
            try? modelContext.save()
            dismiss()
          }
        }
      }
    }
  }

  private var metricPicker: some View {
    Picker(String(localized: "シェアする値"), selection: $selectedMetric) {
      ForEach(SummaryMetric.allCases) { Text($0.displayName).tag($0) }
    }
    .pickerStyle(.segmented)
  }

  private var gauge: some View {
    AnalogGaugeView(
      speedMPS: selectedMetric.value(from: summary),
      unit: unit,
      profile: .profile(for: summary.vehicle),
      peakMPS: summary.maxSpeed,
      caption: selectedMetric.displayName
    )
    .frame(height: gaugeHeight)
  }

  /// 計器の下（横長では右）に並べるもの
  @ViewBuilder private var details: some View {
    if isWide { metricPicker }

    Grid(horizontalSpacing: 24, verticalSpacing: 8) {
      GridRow {
        Text(String(localized: "距離")).foregroundStyle(.secondary)
        Text(unit.formattedDistance(meters: summary.distance)).monospacedDigit()
      }
      GridRow {
        Text(String(localized: "経過")).foregroundStyle(.secondary)
        Text(
          Duration.seconds(summary.elapsed)
            .formatted(.time(pattern: .hourMinuteSecond))
        ).monospacedDigit()
      }
      GridRow {
        Text(String(localized: "走行")).foregroundStyle(.secondary)
        Text(
          Duration.seconds(summary.movingDuration)
            .formatted(.time(pattern: .hourMinuteSecond))
        ).monospacedDigit()
      }
    }
    .font(.callout)

    if summary.vehicle.showsRunCurve, summary.runCurve.count > 1 {
      RunCurveView(
        points: summary.runCurve, unit: unit,
        color: VehicleProfile.profile(for: summary.vehicle).theme.accentColor
      )
      .frame(height: 120)
    }

    if !summary.isReliable {
      Label(
        String(localized: "測位の欠損が多いため、距離と平均速度は目安です"),
        systemImage: "info.circle"
      )
      .font(.caption)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
    }

    if let record {
      RecordNoteField(record: record)
        .focused($editingNote)
        .id("note")
    }

    Button {
      composing = ShareSnapshot(
        vehicle: summary.vehicle,
        unit: unit,
        currentSpeedMPS: nil,
        summary: summary,
        value: .summary(selectedMetric),
        photo: nil,
        capturedAt: summary.endedAt,
        track: record?.track ?? []
      )
    } label: {
      Label(String(localized: "シェア"), systemImage: "square.and.arrow.up")
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.borderedProminent)
    .controlSize(.large)
  }
}

// MARK: - 共有シート

@MainActor
func presentShareSheet(url: URL, text: String) {
  guard
    let scene = UIApplication.shared.connectedScenes
      .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
    var root = scene.keyWindow?.rootViewController
  else { return }
  // シート表示中はルートから出せないので、いちばん手前の画面から出す
  while let presented = root.presentedViewController { root = presented }

  let vc = UIActivityViewController(activityItems: [url, text], applicationActivities: nil)
  // iPad 対応
  vc.popoverPresentationController?.sourceView = root.view
  vc.popoverPresentationController?.sourceRect = CGRect(
    x: root.view.bounds.midX, y: root.view.bounds.maxY - 40, width: 0, height: 0)
  root.present(vc, animated: true)
}

// MARK: - sheet(item:) 用

extension SessionSummary: Identifiable {
  public var id: Date { startedAt }
}

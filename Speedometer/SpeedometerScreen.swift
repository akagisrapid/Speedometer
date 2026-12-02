import PhotosUI
import SwiftData
import SwiftUI

enum GaugeStyle: String, CaseIterable, Identifiable {
    case analog, digital
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .analog:  String(localized: "アナログ")
        case .digital: String(localized: "デジタル")
        }
    }
}

struct SpeedometerScreen: View {

    @Environment(\.modelContext) private var modelContext
    /// iPhone 横向きで .compact になる
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var tracker = SpeedTracker()
    @AppStorage("lastVehicle") private var vehicle: Vehicle = .car
    @State private var gaugeStyle: GaugeStyle = .analog

    @AppStorage("speedUnit") private var unitRaw: String = SpeedUnit.deviceDefault.rawValue
    private var unit: SpeedUnit { SpeedUnit(rawValue: unitRaw) ?? .kmh }

    @State private var finishedSummary: SessionSummary?
    @State private var selectedMetric: SummaryMetric = .maxSpeed

    @State private var photoItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var shareURL: URL?

    private var profile: VehicleProfile { .profile(for: vehicle) }
    private var isRecording: Bool { tracker.session != nil }

    /// 走行中は誤操作を避けるためシェア導線を伏せる（歩行程度まで）
    private var isMoving: Bool { tracker.speed > 2.5 }

    /// 新幹線を横向きで見ているときは運転台風の横長計器だけを全画面で出す
    private var showsShinkansenPanel: Bool {
        vehicle == .shinkansen && verticalSizeClass == .compact
    }

    var body: some View {
        NavigationStack {
            if showsShinkansenPanel {
                ShinkansenPanelView(
                    speedMPS: tracker.speed,
                    unit: unit,
                    isStale: tracker.fixState == .lost
                )
                .ignoresSafeArea()
                .toolbar(.hidden, for: .navigationBar, .tabBar)
            } else {
                portraitContent
            }
        }
        .onAppear {
            tracker.profile = profile
            tracker.start()
        }
        .onChange(of: vehicle) { _, new in
            tracker.profile = .profile(for: new)
        }
    }

    private var portraitContent: some View {
            Group {
                if verticalSizeClass == .compact {
                    // 横向き：左に速度計、右に状態と操作
                    HStack(spacing: 16) {
                        gauge
                        VStack(spacing: 16) {
                            statusBar
                            if let session = tracker.session {
                                liveSessionPanel(session)
                            }
                            Spacer(minLength: 0)
                            controls
                        }
                    }
                } else {
                    VStack(spacing: 16) {
                        statusBar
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
            .background(Color(.systemBackground))
            .navigationTitle(String(localized: "速度計"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .onChange(of: photoItem) { _, item in
                Task { await loadPhoto(item) }
            }
            .sheet(item: $finishedSummary) { summary in
                SessionResultSheet(
                    summary: summary,
                    unit: unit,
                    photo: photo,
                    selectedMetric: $selectedMetric
                )
            }
    }

    // MARK: 計器

    private var gauge: some View {
        Group {
            switch gaugeStyle {
            case .analog:
                AnalogGaugeView(
                    speedMPS: tracker.speed,
                    unit: unit,
                    profile: profile,
                    peakMPS: tracker.session?.maxSpeed,
                    caption: vehicle.displayName,
                    isStale: tracker.fixState == .lost
                )
            case .digital:
                DigitalGaugeView(
                    speedMPS: tracker.speed,
                    unit: unit,
                    profile: profile,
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
            Label(String(localized: "測位ロスト（トンネルなど）"), systemImage: "antenna.radiowaves.left.and.right.slash")
                .foregroundStyle(.orange)
        case .tracking:
            if let s = tracker.lastSample {
                Text(String(localized: "精度 ±\(unit.formattedWithSymbol(fromMetersPerSecond: s.speedAccuracy, fractionDigits: 1))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 記録中パネル

    private func liveSessionPanel(_ session: RecordingSession) -> some View {
        HStack(spacing: 24) {
            statChip(String(localized: "最高"),
                     unit.formattedWithSymbol(fromMetersPerSecond: session.maxSpeed))
            statChip(String(localized: "距離"),
                     unit.formattedDistance(meters: session.distance))
            statChip(String(localized: "時間"),
                     Duration.seconds(session.elapsed).formatted(.time(pattern: .hourMinuteSecond)))
        }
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
            .padding(.horizontal)

            HStack(spacing: 12) {
                Button {
                    toggleRecording()
                } label: {
                    Label(isRecording ? String(localized: "記録を終了")
                                      : String(localized: "記録を開始"),
                          systemImage: isRecording ? "stop.circle.fill" : "record.circle")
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
                .disabled(isMoving)
            }
            .controlSize(.large)
            .padding(.horizontal)

            if isMoving {
                Text(String(localized: "停車中のみシェアできます"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Picker(String(localized: "表示"), selection: $gaugeStyle) {
                ForEach(GaugeStyle.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.menu)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker(String(localized: "単位"), selection: $unitRaw) {
                    ForEach(SpeedUnit.allCases) { Text($0.symbol).tag($0.rawValue) }
                }
                PhotosPicker(String(localized: "写真を選ぶ"), selection: $photoItem, matching: .images)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: アクション

    private func toggleRecording() {
        if let session = tracker.session {
            let summary = session.finish()
            tracker.session = nil

            // 端末に保存する。AT Protocol への公開は記録詳細から任意で行う
            let track = TrackCodec.simplify(session.trackCoordinates)
            let record = SpeedRecord(summary: summary, track: track)
            modelContext.insert(record)
            try? modelContext.save()

            selectedMetric = .maxSpeed
            finishedSummary = summary
        } else {
            tracker.session = RecordingSession(vehicle: vehicle)
        }
    }

    private func shareInstant() {
        let snapshot = ShareSnapshot(
            kind: .instant(speedMPS: tracker.speed),   // 押した瞬間の値で固定
            vehicle: vehicle,
            unit: unit,
            photo: photo,
            capturedAt: .now
        )
        shareURL = ShareCardRenderer.render(snapshot)
        if let shareURL {
            presentShareSheet(url: shareURL, text: snapshot.shareText)
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item,
              let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        photo = image
    }
}

// MARK: - 記録結果シート

struct SessionResultSheet: View {
    let summary: SessionSummary
    let unit: SpeedUnit
    let photo: UIImage?
    @Binding var selectedMetric: SummaryMetric

    @Environment(\.dismiss) private var dismiss
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Picker(String(localized: "シェアする値"), selection: $selectedMetric) {
                    ForEach(SummaryMetric.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)

                AnalogGaugeView(
                    speedMPS: selectedMetric.value(from: summary),
                    unit: unit,
                    profile: .profile(for: summary.vehicle),
                    peakMPS: summary.maxSpeed,
                    caption: selectedMetric.displayName
                )
                .frame(maxHeight: 300)

                Grid(horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        Text(String(localized: "距離")).foregroundStyle(.secondary)
                        Text(unit.formattedDistance(meters: summary.distance)).monospacedDigit()
                    }
                    GridRow {
                        Text(String(localized: "経過")).foregroundStyle(.secondary)
                        Text(Duration.seconds(summary.elapsed)
                            .formatted(.time(pattern: .hourMinuteSecond))).monospacedDigit()
                    }
                    GridRow {
                        Text(String(localized: "走行")).foregroundStyle(.secondary)
                        Text(Duration.seconds(summary.movingDuration)
                            .formatted(.time(pattern: .hourMinuteSecond))).monospacedDigit()
                    }
                }
                .font(.callout)

                if !summary.isReliable {
                    Label(String(localized: "測位の欠損が多いため、距離と平均速度は目安です"),
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Spacer()

                Button {
                    let snapshot = ShareSnapshot(
                        kind: .session(summary: summary, metric: selectedMetric),
                        vehicle: summary.vehicle,
                        unit: unit,
                        photo: photo,
                        capturedAt: summary.endedAt
                    )
                    if let url = ShareCardRenderer.render(snapshot) {
                        presentShareSheet(url: url, text: snapshot.shareText)
                    }
                } label: {
                    Label(String(localized: "シェア"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding()
            .navigationTitle(String(localized: "記録結果"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "閉じる")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - 共有シート

@MainActor
func presentShareSheet(url: URL, text: String) {
    guard let scene = UIApplication.shared.connectedScenes
            .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
          let root = scene.keyWindow?.rootViewController else { return }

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

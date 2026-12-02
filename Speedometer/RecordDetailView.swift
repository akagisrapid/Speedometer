import MapKit
import Photos
import SwiftData
import SwiftUI

struct RecordDetailView: View {

  @Bindable var record: SpeedRecord
  let unit: SpeedUnit

  @Environment(\.modelContext) private var context
  @Environment(ATAccount.self) private var account
  @State private var selectedMetric: SummaryMetric = .maxSpeed
  @State private var isEditing = false
  @State private var photos: [UIImage] = []

  @State private var showingPublish = false
  @State private var confirmingUnpublish = false
  @State private var publishError: String?
  @State private var isUnpublishing = false

  private var profile: VehicleProfile { .profile(for: record.vehicle) }

  private var displayedSpeed: Double {
    switch selectedMetric {
    case .maxSpeed: record.maxSpeedMPS
    case .averageSpeed: record.averageSpeedMPS
    case .movingAverageSpeed: record.movingAverageSpeedMPS
    }
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 24) {
        gaugeBlock
        statsGrid
        if !record.track.isEmpty { mapBlock }
        metadataBlock
        if !photos.isEmpty { photoStrip }
        if let note = record.note, !note.isEmpty { noteBlock(note) }
        publishBlock
      }
      .padding()
    }
    .navigationTitle(record.lineName ?? record.vehicle.displayName)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(String(localized: "編集")) { isEditing = true }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          share()
        } label: {
          Image(systemName: "square.and.arrow.up")
        }
      }
    }
    .sheet(isPresented: $isEditing) {
      // catalog は環境から注入する想定
      Text(String(localized: "詳細を編集"))
    }
    .sheet(isPresented: $showingPublish) {
      PublishSheet(record: record, unit: unit)
    }
    .confirmationDialog(
      String(localized: "公開を取り消しますか？"),
      isPresented: $confirmingUnpublish,
      titleVisibility: .visible
    ) {
      Button(String(localized: "公開を取り消す"), role: .destructive) { unpublish() }
      Button(String(localized: "キャンセル"), role: .cancel) {}
    } message: {
      Text(String(localized: "あなたのリポジトリから削除します。端末の記録は残ります。すでに他のサービスが取得した複製は消せません。"))
    }
    .task { await loadPhotos() }
  }

  // MARK: AT Protocol

  private var publishBlock: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionTitle(String(localized: "AT Protocol"))

      VStack(alignment: .leading, spacing: 10) {
        if record.isPublished {
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text(String(localized: "公開中"))
              if let date = record.publishedAt {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Text(
                record.publishedWithTrack
                  ? String(localized: "経路あり")
                  : String(localized: "経路なし")
              )
              .font(.caption)
              .foregroundStyle(.secondary)
            }
          } icon: {
            Image(systemName: "globe")
          }

          if let uri = record.atURI {
            Text(uri)
              .font(.caption2.monospaced())
              .foregroundStyle(.tertiary)
              .textSelection(.enabled)
              .lineLimit(2)
          }

          HStack {
            Button(String(localized: "内容を更新")) { showingPublish = true }
              .buttonStyle(.bordered)
            Button(String(localized: "公開を取り消す"), role: .destructive) {
              confirmingUnpublish = true
            }
            .buttonStyle(.bordered)
            .disabled(isUnpublishing)
          }
        } else {
          Text(String(localized: "この記録は端末内にだけ保存されています。"))
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Button {
            showingPublish = true
          } label: {
            Label(String(localized: "AT Protocol に公開"), systemImage: "globe")
          }
          .buttonStyle(.borderedProminent)
        }

        if let publishError {
          Text(publishError)
            .font(.caption)
            .foregroundStyle(.red)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private func unpublish() {
    isUnpublishing = true
    publishError = nil
    Task {
      defer { isUnpublishing = false }
      do {
        try await RidePublisher(account: account).unpublish(record)
        try? context.save()
      } catch {
        publishError = error.localizedDescription
      }
    }
  }

  // MARK: 速度計

  private var gaugeBlock: some View {
    VStack(spacing: 12) {
      Picker("", selection: $selectedMetric) {
        ForEach(SummaryMetric.allCases) { Text($0.displayName).tag($0) }
      }
      .pickerStyle(.segmented)

      AnalogGaugeView(
        speedMPS: displayedSpeed,
        unit: unit,
        profile: profile,
        peakMPS: selectedMetric == .maxSpeed ? nil : record.maxSpeedMPS,
        caption: selectedMetric.displayName
      )
      .frame(maxHeight: 280)
    }
  }

  // MARK: 数値

  private var statsGrid: some View {
    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
      GridRow {
        statCell(
          String(localized: "距離"),
          unit.formattedDistance(meters: record.distanceMeters))
        statCell(
          String(localized: "所要"),
          Duration.seconds(record.elapsedSeconds)
            .formatted(.time(pattern: .hourMinuteSecond)))
      }
      GridRow {
        statCell(
          String(localized: "走行時間"),
          Duration.seconds(record.movingSeconds)
            .formatted(.time(pattern: .hourMinuteSecond)))
        statCell(
          String(localized: "停車時間"),
          Duration.seconds(max(0, record.elapsedSeconds - record.movingSeconds))
            .formatted(.time(pattern: .hourMinuteSecond)))
      }
    }
  }

  private func statCell(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.system(.title3, design: .rounded, weight: .medium))
        .monospacedDigit()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
  }

  // MARK: 地図

  private var mapBlock: some View {
    let track = record.track
    return VStack(alignment: .leading, spacing: 8) {
      sectionTitle(String(localized: "経路"))

      Map(initialPosition: .region(region(for: track))) {
        MapPolyline(coordinates: track)
          .stroke(profile.theme.accentColor, lineWidth: 4)

        if let start = track.first {
          Marker(
            record.startStation ?? String(localized: "開始"),
            systemImage: "flag",
            coordinate: start
          )
          .tint(.green)
        }
        if let end = track.last {
          Marker(
            record.endStation ?? String(localized: "終了"),
            systemImage: "flag.checkered",
            coordinate: end
          )
          .tint(.red)
        }
      }
      .frame(height: 240)
      .clipShape(RoundedRectangle(cornerRadius: 14))
      .allowsHitTesting(false)

      if !record.isReliable {
        Label(
          String(localized: "測位の欠損があるため、経路は一部直線で補間されています"),
          systemImage: "exclamationmark.triangle"
        )
        .font(.caption2)
        .foregroundStyle(.secondary)
      }
    }
  }

  private func region(for track: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
    guard !track.isEmpty else {
      return MKCoordinateRegion(
        center: .init(latitude: 35.68, longitude: 139.76),
        span: .init(latitudeDelta: 1, longitudeDelta: 1))
    }
    let lats = track.map(\.latitude)
    let lons = track.map(\.longitude)
    let center = CLLocationCoordinate2D(
      latitude: (lats.min()! + lats.max()!) / 2,
      longitude: (lons.min()! + lons.max()!) / 2)
    let span = MKCoordinateSpan(
      latitudeDelta: max(0.01, (lats.max()! - lats.min()!) * 1.4),
      longitudeDelta: max(0.01, (lons.max()! - lons.min()!) * 1.4))
    return MKCoordinateRegion(center: center, span: span)
  }

  // MARK: メタデータ

  private var metadataBlock: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionTitle(String(localized: "詳細"))

      VStack(spacing: 0) {
        metaRow(String(localized: "乗り物"), record.vehicle.displayName)
        if let line = record.lineName {
          metaRow(String(localized: "路線"), line)
        }
        if let op = record.operatorName {
          metaRow(String(localized: "事業者"), op)
        }
        if let train = record.trainLabel {
          metaRow(String(localized: "列車"), train)
        }
        if let type = record.serviceType {
          metaRow(String(localized: "種別"), type)
        }
        if let stock = record.rollingStock {
          metaRow(String(localized: "車両"), stock)
        }
        if let formation = record.formationCode {
          metaRow(String(localized: "編成"), formation)
        }
        if let section = record.sectionLabel {
          metaRow(String(localized: "区間"), section)
        }
        metaRow(
          String(localized: "乗車"),
          format(record.startedAt))
        metaRow(
          String(localized: "降車"),
          format(record.endedAt), isLast: true)
      }
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private func metaRow(_ label: String, _ value: String, isLast: Bool = false) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text(label)
          .foregroundStyle(.secondary)
        Spacer()
        Text(value)
          .multilineTextAlignment(.trailing)
      }
      .font(.subheadline)
      .padding(.horizontal, 12)
      .padding(.vertical, 10)

      if !isLast {
        Divider().padding(.leading, 12)
      }
    }
  }

  /// 記録時のタイムゾーンで表示する。海外乗車の記録がずれないように。
  private func format(_ date: Date) -> String {
    record.formattedDate(date)
  }

  // MARK: 写真

  private var photoStrip: some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionTitle(String(localized: "写真"))
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(Array(photos.enumerated()), id: \.offset) { _, image in
            Image(uiImage: image)
              .resizable()
              .scaledToFill()
              .frame(width: 140, height: 140)
              .clipShape(RoundedRectangle(cornerRadius: 12))
          }
        }
      }
    }
  }

  private func noteBlock(_ note: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      sectionTitle(String(localized: "メモ"))
      Text(note)
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private func sectionTitle(_ text: String) -> some View {
    Text(text)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  // MARK: 処理

  private func loadPhotos() async {
    guard !record.photoAssetIdentifiers.isEmpty else { return }
    let assets = PHAsset.fetchAssets(
      withLocalIdentifiers: record.photoAssetIdentifiers,
      options: nil)
    let manager = PHImageManager.default()
    let options = PHImageRequestOptions()
    options.isNetworkAccessAllowed = true
    options.deliveryMode = .highQualityFormat

    var loaded: [UIImage] = []
    assets.enumerateObjects { asset, _, _ in
      manager.requestImage(
        for: asset,
        targetSize: CGSize(width: 600, height: 600),
        contentMode: .aspectFill,
        options: options
      ) { image, _ in
        if let image { loaded.append(image) }
      }
    }
    photos = loaded
  }

  private func share() {
    let summary = SessionSummary(
      vehicle: record.vehicle,
      startedAt: record.startedAt,
      endedAt: record.endedAt,
      maxSpeed: record.maxSpeedMPS,
      distance: record.distanceMeters,
      elapsed: record.elapsedSeconds,
      movingDuration: record.movingSeconds,
      dropoutDuration: record.dropoutSeconds
    )
    let snapshot = ShareSnapshot(
      kind: .session(summary: summary, metric: selectedMetric),
      vehicle: record.vehicle,
      unit: unit,
      photo: photos.first,
      capturedAt: record.endedAt
    )
    if let url = ShareCardRenderer.render(snapshot) {
      presentShareSheet(url: url, text: snapshot.shareText)
    }
  }
}

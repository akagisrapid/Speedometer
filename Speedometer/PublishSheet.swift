import MapKit
import SwiftData
import SwiftUI

/// 公開前の確認画面。何が公開されるかを、経路の地図も含めて見せてから書き込む
struct PublishSheet: View {

  @Bindable var record: SpeedRecord
  let unit: SpeedUnit

  @Environment(ATAccount.self) private var account
  @Environment(\.modelContext) private var context
  @Environment(\.dismiss) private var dismiss

  @State private var trackMode: TrackPublishMode = .none
  @State private var isWorking = false
  @State private var errorMessage: String?

  private var publishableTrack: PublishableTrack? {
    TrackPrivacy.publishableTrack(for: record, mode: trackMode)
  }

  var body: some View {
    NavigationStack {
      Form {
        contentSection
        trackSection
        notPublishedSection
        warningSection

        if let errorMessage {
          Section {
            Text(errorMessage)
              .foregroundStyle(.red)
              .font(.footnote)
          }
        }
      }
      .navigationTitle(
        record.isPublished
          ? String(localized: "公開内容を更新")
          : String(localized: "AT Protocol に公開")
      )
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(String(localized: "キャンセル")) { dismiss() }
            .disabled(isWorking)
        }
        ToolbarItem(placement: .confirmationAction) {
          if isWorking {
            ProgressView()
          } else {
            Button(
              record.isPublished
                ? String(localized: "更新")
                : String(localized: "公開")
            ) {
              publish()
            }
            .disabled(!account.isSignedIn)
          }
        }
      }
      .onAppear {
        // プレビューと実際の公開で同じ半径を使うため、表示前に確定させる
        TrackPrivacy.assignTrimRadiusIfNeeded(to: record)
        try? context.save()
        // 公開済みなら前回の選択、未公開なら乗り物ごとの既定から始める
        if record.isPublished {
          trackMode =
            !record.publishedWithTrack ? .none
            : record.publishedTrackTrimmed ? .trimmed : .full
        } else {
          trackMode = .defaultMode(for: record.vehicle)
        }
      }
    }
  }

  // MARK: 公開される内容

  private var contentSection: some View {
    Section {
      row(String(localized: "乗り物"), record.vehicle.displayName)
      row(
        String(localized: "日時"),
        record.formattedDate(record.startedAt))
      row(
        String(localized: "最高速度"),
        unit.formattedWithSymbol(fromMetersPerSecond: record.maxSpeedMPS))
      row(String(localized: "距離"), unit.formattedDistance(meters: record.distanceMeters))
      row(
        String(localized: "所要時間"),
        Duration.seconds(record.elapsedSeconds).formatted(.time(pattern: .hourMinuteSecond)))
      if let line = record.lineName {
        row(String(localized: "路線"), line)
      }
      if let train = record.trainLabel {
        row(String(localized: "列車"), train)
      }
      if let section = record.sectionLabel {
        row(String(localized: "区間"), section)
      }
    } header: {
      Text(String(localized: "公開される内容"))
    }
  }

  private func row(_ label: String, _ value: String) -> some View {
    LabeledContent(label) {
      Text(value).monospacedDigit()
    }
  }

  // MARK: 経路

  @ViewBuilder
  private var trackSection: some View {
    if record.track.count >= 2 {
      Section {
        Picker(String(localized: "経路"), selection: $trackMode) {
          ForEach(TrackPublishMode.allCases) { mode in
            Text(mode.label).tag(mode)
          }
        }
        .pickerStyle(.segmented)

        if let track = publishableTrack {
          Map(initialPosition: .automatic) {
            ForEach(Array(track.segments.enumerated()), id: \.offset) { _, segment in
              MapPolyline(coordinates: segment)
                .stroke(.tint, lineWidth: 4)
            }
          }
          // 選択を変えたら地図を作り直して表示範囲を合わせ直す
          .id(trackMode)
          .frame(height: 220)
          .listRowInsets(EdgeInsets())
          .allowsHitTesting(false)
        }
      } header: {
        Text(String(localized: "経路"))
      } footer: {
        trackFooter
      }
    }
  }

  @ViewBuilder
  private var trackFooter: some View {
    VStack(alignment: .leading, spacing: 4) {
      switch trackMode {
      case .none:
        Text(String(localized: "経路は公開しません。"))
      case .trimmed:
        if let track = publishableTrack {
          Text(
            String(
              localized:
                "始点と終点の周囲 約\(Int(track.trimmedRadius / 100) * 100)m を削った経路を公開します。地図に表示されている部分だけが公開されます。"
            ))
        } else {
          Text(String(localized: "端点を削ると公開できる経路が残らないため、経路は公開しません。"))
        }
      case .full:
        Text(String(localized: "経路を削らずにそのまま公開します。"))
        if TrackPublishMode.defaultMode(for: record.vehicle) != .full {
          Text(String(localized: "始点と終点の位置（自宅や勤務先など）がわかる状態で公開されます。"))
            .foregroundStyle(.orange)
        }
      }
      // 削らずに公開した経路は、あとから削っても複製が残る
      if record.isPublished, record.publishedWithTrack, !record.publishedTrackTrimmed,
        trackMode != .full
      {
        Text(String(localized: "前回そのまま公開した経路は、他のサービスに複製が残っている可能性があります。"))
          .foregroundStyle(.orange)
      }
    }
  }

  // MARK: 公開しないもの

  private var notPublishedSection: some View {
    Section {
      Label(String(localized: "メモ"), systemImage: "note.text")
      Label(String(localized: "写真"), systemImage: "photo")
    } header: {
      Text(String(localized: "公開しないもの"))
    }
    .foregroundStyle(.secondary)
  }

  // MARK: 注意

  private var warningSection: some View {
    Section {
      if account.isSignedIn, let handle = account.session?.handle {
        Text(String(localized: "@\(handle) のリポジトリに公開します。"))
      } else {
        Text(String(localized: "公開するには、設定タブで AT Protocol アカウントにサインインしてください。"))
          .foregroundStyle(.orange)
      }
      Text(String(localized: "公開した記録は誰でも見られます。取り消しはできますが、すでに他のサービスが取得した複製は消せません。"))
        .foregroundStyle(.secondary)
    }
    .font(.footnote)
  }

  // MARK: 処理

  private func publish() {
    isWorking = true
    errorMessage = nil
    Task {
      defer { isWorking = false }
      do {
        try await RidePublisher(account: account).publish(record, trackMode: trackMode)
        try? context.save()
        dismiss()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}

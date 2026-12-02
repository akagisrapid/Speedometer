import SwiftData
import SwiftUI

/// 記録終了後に出す入力画面。
/// 設計方針: すべて手入力で完結でき、候補はあくまで入力を短くするための補助。
/// 何も入力しなくても記録は保存できる（後から追記できる）。
struct RecordDetailsEditor: View {

    @Bindable var record: SpeedRecord
    let catalog: RailwayCatalog

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \SpeedRecord.startedAt, order: .reverse) private var pastRecords: [SpeedRecord]

    @State private var suggestions: [LineSuggestion] = []
    @State private var showingLinePicker = false

    /// 選択中の路線から引ける列車名・車両形式の候補
    @State private var trainNameOptions: [String] = []
    @State private var rollingStockOptions: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                summarySection
                lineSection
                trainSection
                stationSection
                timeSection

                Section {
                    TextField(String(localized: "メモ"),
                              text: Binding($record.note, replacingNilWith: ""),
                              axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(String(localized: "記録の詳細"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) {
                        try? context.save()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "あとで")) { dismiss() }
                }
            }
            .task { await buildSuggestions() }
            .sheet(isPresented: $showingLinePicker) {
                LineSearchSheet(catalog: catalog) { line in
                    apply(line)
                }
            }
        }
    }

    // MARK: 記録サマリー（編集不可）

    private var summarySection: some View {
        Section {
            LabeledContent(String(localized: "最高速度")) {
                Text(SpeedUnit.deviceDefault
                    .formattedWithSymbol(fromMetersPerSecond: record.maxSpeedMPS))
                    .monospacedDigit()
            }
            LabeledContent(String(localized: "距離")) {
                Text(SpeedUnit.deviceDefault.formattedDistance(meters: record.distanceMeters))
                    .monospacedDigit()
            }
            if !record.isReliable {
                Label(String(localized: "測位の欠損が多い記録です"),
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 路線

    private var lineSection: some View {
        Section {
            // 手入力が主。候補は下のチップから
            TextField(String(localized: "路線名"),
                      text: Binding($record.lineName, replacingNilWith: ""))
                .onChange(of: record.lineName) { _, _ in
                    record.lineSource = .userEdited
                }

            TextField(String(localized: "事業者（任意）"),
                      text: Binding($record.operatorName, replacingNilWith: ""))

            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions) { suggestion in
                            suggestionChip(suggestion)
                        }
                        Button {
                            showingLinePicker = true
                        } label: {
                            Label(String(localized: "検索"), systemImage: "magnifyingglass")
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.quaternary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 0))
            }
        } header: {
            Text(String(localized: "路線"))
        } footer: {
            Text(String(localized: "候補は入力補助です。直接入力しても構いません。"))
        }
    }

    private func suggestionChip(_ suggestion: LineSuggestion) -> some View {
        Button {
            apply(suggestion.line)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(suggestion.line.name)
                    .font(.subheadline)
                if !suggestion.reasonLabel.isEmpty {
                    Text(suggestion.reasonLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                record.lineName == suggestion.line.name ? AnyShapeStyle(.tint.opacity(0.2))
                                                        : AnyShapeStyle(.quaternary),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 列車

    private var trainSection: some View {
        Section {
            HStack {
                TextField(String(localized: "列車名"),
                          text: Binding($record.trainName, replacingNilWith: ""))
                TextField(String(localized: "号数"),
                          value: $record.trainNumber, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text(String(localized: "号"))
                    .foregroundStyle(.secondary)
            }

            if !trainNameOptions.isEmpty {
                chipRow(trainNameOptions, selected: record.trainName) { name in
                    record.trainName = name
                }
            }

            TextField(String(localized: "種別（特急・快速など）"),
                      text: Binding($record.serviceType, replacingNilWith: ""))

            TextField(String(localized: "車両形式"),
                      text: Binding($record.rollingStock, replacingNilWith: ""))

            if !rollingStockOptions.isEmpty {
                chipRow(rollingStockOptions, selected: record.rollingStock) { stock in
                    record.rollingStock = stock
                }
            }

            TextField(String(localized: "編成番号（任意）"),
                      text: Binding($record.formationCode, replacingNilWith: ""))
        } header: {
            Text(String(localized: "列車"))
        }
    }

    private func chipRow(_ options: [String],
                         selected: String?,
                         onTap: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    Button {
                        onTap(option)
                    } label: {
                        Text(option)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                selected == option ? AnyShapeStyle(.tint.opacity(0.2))
                                                   : AnyShapeStyle(.quaternary),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 0))
    }

    // MARK: 駅

    private var stationSection: some View {
        Section {
            TextField(String(localized: "乗車駅"),
                      text: Binding($record.startStation, replacingNilWith: ""))
            TextField(String(localized: "降車駅"),
                      text: Binding($record.endStation, replacingNilWith: ""))
        } header: {
            Text(String(localized: "区間"))
        } footer: {
            Text(String(localized: "軌跡の端点から最寄り駅を初期値として入れています。"))
        }
    }

    // MARK: 時刻

    private var timeSection: some View {
        Section {
            DatePicker(String(localized: "乗車"),
                       selection: $record.startedAt)
            DatePicker(String(localized: "降車"),
                       selection: $record.endedAt)
        } header: {
            Text(String(localized: "時刻"))
        } footer: {
            Text(record.timeZone.identifier)
                .font(.caption2)
        }
    }

    // MARK: 処理

    private func apply(_ line: CatalogLine) {
        record.lineName = line.name
        record.operatorName = line.operatorName
        record.lineSource = .userEdited
        record.lineConfidence = 1.0
        trainNameOptions = line.trainNames
        rollingStockOptions = line.rollingStocks
    }

    private func buildSuggestions() async {
        let track = record.track

        // 使用履歴の集計
        var usage: [String: SuggestionEngine.UsageStats] = [:]
        for past in pastRecords where past.id != record.id {
            guard let name = past.lineName, !name.isEmpty else { continue }
            var stats = usage[name] ?? .init()
            stats.count += 1
            stats.lastUsed = max(stats.lastUsed, past.startedAt)
            usage[name] = stats
        }

        // 直前の記録
        let previous = pastRecords.first { $0.id != record.id }

        let nearby = await catalog.nearbyLines(along: track, limit: 6)
        let nearestStation = track.first.flatMap { point in
            // 乗車駅の初期値も同時に埋める
            Optional(point)
        }

        var stationName: String?
        if let first = track.first {
            let near = await catalog.nearbyStations(to: first, limit: 1)
            if let closest = near.first, closest.distance < 1500 {
                stationName = closest.station.name
                if record.startStation == nil { record.startStation = closest.station.name }
            }
        }
        if let last = track.last, record.endStation == nil {
            let near = await catalog.nearbyStations(to: last, limit: 1)
            if let closest = near.first, closest.distance < 1500 {
                record.endStation = closest.station.name
            }
        }
        _ = nearestStation

        // 名前をキーにしているので id ベースのマップを名前ベースに読み替える
        let allLines = await catalog.lines
        let lineByName = Dictionary(allLines.map { ($0.name, $0) },
                                    uniquingKeysWith: { a, _ in a })

        suggestions = SuggestionEngine.suggestions(
            usage: usage,
            previousLineID: previous?.lineName,
            previousEndedAt: previous?.endedAt,
            nearby: nearby,
            nearestStationName: stationName,
            catalog: lineByName
        )

        // すでに路線が入っていれば列車名候補も出す
        if let name = record.lineName, let line = lineByName[name] {
            trainNameOptions = line.trainNames
            rollingStockOptions = line.rollingStocks
        }
    }
}

// MARK: - 路線検索シート

struct LineSearchSheet: View {
    let catalog: RailwayCatalog
    let onSelect: (CatalogLine) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CatalogLine] = []

    var body: some View {
        NavigationStack {
            List(results) { line in
                Button {
                    onSelect(line)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.name)
                        Text(line.operatorName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: String(localized: "路線名・読みがな"))
            .task(id: query) {
                results = await catalog.search(query)
            }
            .navigationTitle(String(localized: "路線を検索"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "閉じる")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Optional String を TextField に繋ぐ

extension Binding where Value == String {
    init(_ source: Binding<String?>, replacingNilWith placeholder: String) {
        self.init(
            get: { source.wrappedValue ?? placeholder },
            set: { source.wrappedValue = $0.isEmpty ? nil : $0 }
        )
    }
}

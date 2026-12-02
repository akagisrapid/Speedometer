import SwiftData
import SwiftUI

// MARK: - 絞り込み条件

enum RecordFilter: Hashable {
    case all
    case vehicle(Vehicle)
    case line(String)
}

enum RecordSort: String, CaseIterable, Identifiable {
    case newest
    case fastest
    case longest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .newest:  String(localized: "新しい順")
        case .fastest: String(localized: "速い順")
        case .longest: String(localized: "長い順")
        }
    }
}

// MARK: - 一覧

struct RecordListView: View {

    @Query(sort: \SpeedRecord.startedAt, order: .reverse)
    private var allRecords: [SpeedRecord]

    @Environment(\.modelContext) private var context

    @AppStorage("speedUnit") private var unitRaw: String = SpeedUnit.deviceDefault.rawValue
    private var unit: SpeedUnit { SpeedUnit(rawValue: unitRaw) ?? .kmh }

    @Environment(ATAccount.self) private var account

    @State private var filter: RecordFilter = .all
    @State private var sort: RecordSort = .newest
    @State private var searchText = ""

    /// 削除しようとしている記録のうち、公開済みのものを含むとき確認を出す
    @State private var pendingDeletion: [SpeedRecord] = []
    @State private var confirmingDeletion = false

    var body: some View {
        NavigationStack {
            Group {
                if allRecords.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle(String(localized: "記録"))
            .searchable(text: $searchText,
                        prompt: String(localized: "路線・列車・駅・メモ"))
            .toolbar { toolbarContent }
        }
    }

    // MARK: 本体

    private var list: some View {
        List {
            if filter == .all, searchText.isEmpty {
                Section { totalsCard }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
            }

            ForEach(groupedRecords, id: \.key) { group in
                Section {
                    ForEach(group.records) { record in
                        NavigationLink {
                            RecordDetailView(record: record, unit: unit)
                        } label: {
                            RecordRow(record: record, unit: unit)
                        }
                    }
                    .onDelete { offsets in
                        delete(offsets, in: group.records)
                    }
                } header: {
                    monthHeader(group)
                }
            }
        }
        .listStyle(.insetGrouped)
        .confirmationDialog(String(localized: "公開済みの記録が含まれています"),
                            isPresented: $confirmingDeletion,
                            titleVisibility: .visible) {
            if account.isSignedIn {
                Button(String(localized: "公開も取り消して削除"), role: .destructive) {
                    deleteIncludingPublished()
                }
            }
            Button(String(localized: "端末からのみ削除"), role: .destructive) {
                deleteLocally(pendingDeletion)
            }
            Button(String(localized: "キャンセル"), role: .cancel) {
                pendingDeletion = []
            }
        } message: {
            Text(String(localized: "端末から削除しても、AT Protocol に公開した記録は残ります。"))
        }
    }

    // MARK: 通算

    private var totalsCard: some View {
        let totalDistance = allRecords.reduce(0) { $0 + $1.distanceMeters }
        let topSpeed = allRecords.map(\.maxSpeedMPS).max() ?? 0
        let lineCount = Set(allRecords.compactMap(\.lineName)).count

        return HStack(spacing: 0) {
            totalItem(String(localized: "記録"),
                      "\(allRecords.count)")
            Divider().frame(height: 34)
            totalItem(String(localized: "通算距離"),
                      unit.formattedDistance(meters: totalDistance))
            Divider().frame(height: 34)
            totalItem(String(localized: "最速"),
                      unit.formattedWithSymbol(fromMetersPerSecond: topSpeed))
            Divider().frame(height: 34)
            totalItem(String(localized: "路線"),
                      "\(lineCount)")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }

    private func totalItem(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 月ヘッダ

    private func monthHeader(_ group: MonthGroup) -> some View {
        HStack {
            Text(group.title)
            Spacer()
            Text(unit.formattedDistance(meters: group.records.reduce(0) { $0 + $1.distanceMeters }))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: 空状態

    private var emptyState: some View {
        ContentUnavailableView {
            Label(String(localized: "記録がありません"), systemImage: "tram")
        } description: {
            Text(String(localized: "速度計の「記録を開始」で乗車を記録できます。"))
        }
    }

    // MARK: ツールバー

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker(String(localized: "並び順"), selection: $sort) {
                    ForEach(RecordSort.allCases) { Text($0.displayName).tag($0) }
                }

                Divider()

                Button {
                    filter = .all
                } label: {
                    Label(String(localized: "すべて"), systemImage: filter == .all ? "checkmark" : "")
                }

                Menu(String(localized: "乗り物で絞る")) {
                    ForEach(Vehicle.allCases) { v in
                        Button {
                            filter = .vehicle(v)
                        } label: {
                            Label(v.displayName, systemImage: v.symbolName)
                        }
                    }
                }

                if !availableLines.isEmpty {
                    Menu(String(localized: "路線で絞る")) {
                        ForEach(availableLines, id: \.self) { name in
                            Button(name) { filter = .line(name) }
                        }
                    }
                }
            } label: {
                Image(systemName: filter == .all
                      ? "line.3.horizontal.decrease.circle"
                      : "line.3.horizontal.decrease.circle.fill")
            }
        }
    }

    private var availableLines: [String] {
        Array(Set(allRecords.compactMap(\.lineName))).sorted()
    }

    // MARK: 絞り込みとグルーピング

    private var filteredRecords: [SpeedRecord] {
        var result = allRecords

        switch filter {
        case .all:
            break
        case .vehicle(let v):
            result = result.filter { $0.vehicle == v }
        case .line(let name):
            result = result.filter { $0.lineName == name }
        }

        if !searchText.isEmpty {
            let q = RailwayCatalog.normalize(searchText)
            result = result.filter { record in
                [record.lineName, record.trainName, record.serviceType,
                 record.rollingStock, record.startStation, record.endStation, record.note]
                    .compactMap { $0 }
                    .contains { RailwayCatalog.normalize($0).contains(q) }
            }
        }

        switch sort {
        case .newest:  result.sort { $0.startedAt > $1.startedAt }
        case .fastest: result.sort { $0.maxSpeedMPS > $1.maxSpeedMPS }
        case .longest: result.sort { $0.distanceMeters > $1.distanceMeters }
        }

        return result
    }

    struct MonthGroup {
        let key: String
        let title: String
        let records: [SpeedRecord]
    }

    /// 新しい順のときだけ月別に切る。速い順・長い順は 1 つの塊にする
    /// （並べ替えの意図が月区切りで壊れるため）
    private var groupedRecords: [MonthGroup] {
        guard sort == .newest else {
            return [MonthGroup(key: "all",
                               title: sort.displayName,
                               records: filteredRecords)]
        }

        var order: [String] = []
        var buckets: [String: [SpeedRecord]] = [:]

        for record in filteredRecords {
            let components = Calendar.current.dateComponents([.year, .month], from: record.startedAt)
            let key = "\(components.year ?? 0)-\(components.month ?? 0)"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(record)
        }

        return order.compactMap { key in
            guard let records = buckets[key], let first = records.first else { return nil }
            return MonthGroup(
                key: key,
                title: first.startedAt.formatted(.dateTime.year().month(.wide)),
                records: records
            )
        }
    }

    private func delete(_ offsets: IndexSet, in records: [SpeedRecord]) {
        let targets = offsets.map { records[$0] }
        if targets.contains(where: \.isPublished) {
            pendingDeletion = targets
            confirmingDeletion = true
        } else {
            deleteLocally(targets)
        }
    }

    private func deleteLocally(_ targets: [SpeedRecord]) {
        for record in targets {
            context.delete(record)
        }
        try? context.save()
        pendingDeletion = []
    }

    private func deleteIncludingPublished() {
        let targets = pendingDeletion
        Task {
            let publisher = RidePublisher(account: account)
            var failed: [SpeedRecord] = []
            for record in targets where record.isPublished {
                do {
                    try await publisher.unpublish(record)
                } catch {
                    failed.append(record)
                }
            }
            // 公開の取り消しに失敗したものは端末にも残し、あとで詳細画面から再試行できるようにする
            deleteLocally(targets.filter { record in !failed.contains { $0 === record } })
        }
    }
}

// MARK: - 行

struct RecordRow: View {
    let record: SpeedRecord
    let unit: SpeedUnit

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: record.vehicle.symbolName)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                // 1 行目: 路線 + 列車
                HStack(spacing: 6) {
                    if let line = record.lineName {
                        Text(line)
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Text(record.vehicle.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if let train = record.trainLabel {
                        Text(train)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }

                // 2 行目: 区間
                if let section = record.sectionLabel {
                    Text(section)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                // 3 行目: 日時と距離
                HStack(spacing: 8) {
                    Text(record.startedAt.formatted(.dateTime.month().day().hour().minute()))
                    Text(unit.formattedDistance(meters: record.distanceMeters))
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            }

            Spacer(minLength: 4)

            // 最高速度
            VStack(alignment: .trailing, spacing: 0) {
                Text(unit.formattedInteger(fromMetersPerSecond: record.maxSpeedMPS))
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                Text(unit.symbol)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

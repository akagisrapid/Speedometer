import CoreLocation
import Foundation

// MARK: - カタログのデータ

/// バンドルする路線 1 件。
/// 座標は持たない。ここに載せる名前は「利用者が実際に使う呼称」で curation する。
/// （国土数値情報の正式名称をそのまま出すと「宇都宮線」が「東北本線」になってしまう）
struct CatalogLine: Identifiable, Codable, Hashable, Sendable {
    let id: String
    /// 表示名。例: "宇都宮線", "東海道新幹線", "京王井の頭線"
    let name: String
    /// 事業者の表示名。例: "JR東日本", "京王電鉄"
    let operatorName: String
    /// 検索用の読みがな（ひらがな）。例: "うつのみやせん"
    let reading: String
    /// 検索用の別名。例: 宇都宮線 → ["東北本線", "湘南新宿ライン"]
    let aliases: [String]
    /// 新幹線かどうか。速度計のプロファイル既定値に使う
    let isHighSpeed: Bool
    /// この路線で使われる列車名の候補。例: ["のぞみ", "ひかり", "こだま"]
    let trainNames: [String]
    /// この路線で見られる車両形式の候補。例: ["N700S", "N700A"]
    let rollingStocks: [String]

    var qualifiedName: String {
        operatorName.isEmpty ? name : "\(operatorName) \(name)"
    }
}

/// 駅 1 件。位置から路線候補を引くためだけに使う。
struct CatalogStation: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let reading: String
    let latitude: Double
    let longitude: Double
    /// この駅が属する路線の id
    let lineIDs: [String]

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

// MARK: - カタログ本体

/// アプリにバンドルする JSON を読み込んで保持する。
/// 座標索引は駅点のみなので、全国分でも数 MB に収まる。
actor RailwayCatalog {

    private(set) var lines: [CatalogLine] = []
    private(set) var stations: [CatalogStation] = []

    private var lineByID: [String: CatalogLine] = [:]
    /// 0.1 度グリッドの駅索引
    private var stationTiles: [TileKey: [CatalogStation]] = [:]

    struct TileKey: Hashable, Sendable {
        let lat: Int
        let lon: Int
        init(lat: Int, lon: Int) { self.lat = lat; self.lon = lon }
        init(_ c: CLLocationCoordinate2D) {
            lat = Int((c.latitude * 10).rounded(.down))
            lon = Int((c.longitude * 10).rounded(.down))
        }
    }

    func load(linesURL: URL, stationsURL: URL) throws {
        let decoder = JSONDecoder()
        lines = try decoder.decode([CatalogLine].self, from: Data(contentsOf: linesURL))
        stations = try decoder.decode([CatalogStation].self, from: Data(contentsOf: stationsURL))

        lineByID = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })

        stationTiles = [:]
        for station in stations {
            stationTiles[TileKey(station.coordinate), default: []].append(station)
        }
    }

    func line(id: String) -> CatalogLine? { lineByID[id] }

    // MARK: 近傍検索

    /// 座標の近くにある駅を距離順に返す
    func nearbyStations(to coordinate: CLLocationCoordinate2D,
                        limit: Int = 8) -> [(station: CatalogStation, distance: Double)] {
        let key = TileKey(coordinate)
        var pool: [CatalogStation] = []
        for dLat in -1...1 {
            for dLon in -1...1 {
                pool += stationTiles[TileKey(lat: key.lat + dLat, lon: key.lon + dLon)] ?? []
            }
        }

        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return pool
            .map { ($0, origin.distance(from: CLLocation(latitude: $0.latitude,
                                                         longitude: $0.longitude))) }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { (station: $0.0, distance: $0.1) }
    }

    /// 軌跡が通った付近の路線を、駅の重複ヒット数の多い順に返す。
    /// あくまで候補の並べ替えに使うだけで、確信度は出さない。
    func nearbyLines(along track: [CLLocationCoordinate2D],
                     limit: Int = 10) -> [CatalogLine] {
        guard !track.isEmpty else { return [] }

        // 軌跡を適度に間引いてサンプリング
        let stride = max(1, track.count / 30)
        let samples = Swift.stride(from: 0, to: track.count, by: stride).map { track[$0] }

        var scores: [String: Double] = [:]
        for point in samples {
            for (station, distance) in nearbyStations(to: point, limit: 5) {
                // 近い駅ほど強く重み付け（2km で 0 になる）
                let weight = max(0, 1 - distance / 2000)
                guard weight > 0 else { continue }
                for lineID in station.lineIDs {
                    scores[lineID, default: 0] += weight
                }
            }
        }

        return scores
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .compactMap { lineByID[$0.key] }
    }

    // MARK: 文字列検索

    /// 表示名・読みがな・別名・事業者名を対象にした部分一致検索
    func search(_ query: String, limit: Int = 30) -> [CatalogLine] {
        let q = Self.normalize(query)
        guard !q.isEmpty else { return [] }

        var scored: [(CatalogLine, Int)] = []
        for line in lines {
            let name = Self.normalize(line.name)
            let reading = Self.normalize(line.reading)

            let score: Int
            if name == q || reading == q {
                score = 100
            } else if name.hasPrefix(q) || reading.hasPrefix(q) {
                score = 80
            } else if name.contains(q) || reading.contains(q) {
                score = 60
            } else if line.aliases.contains(where: { Self.normalize($0).contains(q) }) {
                score = 40
            } else if Self.normalize(line.operatorName).contains(q) {
                score = 20
            } else {
                continue
            }
            scored.append((line, score))
        }

        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    /// ひらがな/カタカナ・全角半角・大小文字を吸収する
    static func normalize(_ s: String) -> String {
        s.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive],
                  locale: Locale(identifier: "ja_JP"))
            .applyingTransform(.hiraganaToKatakana, reverse: true) ?? s
    }
}

// MARK: - 候補の組み立て

/// 候補 1 件と、なぜ出てきたかの理由。
/// 理由を UI に出すと、ユーザーは選ぶ前に妥当性を判断できる。
struct LineSuggestion: Identifiable, Hashable {
    enum Reason: Hashable {
        case continuation          // 直前の記録の続き
        case frequent(count: Int)  // よく使う
        case recent                // 最近使った
        case nearby(String)        // 近くの駅名
        case search
    }

    let line: CatalogLine
    let reason: Reason

    var id: String { line.id }

    var reasonLabel: String {
        switch reason {
        case .continuation:      String(localized: "直前の続き")
        case .frequent(let n):   String(localized: "\(n)回記録")
        case .recent:            String(localized: "最近")
        case .nearby(let s):     String(localized: "\(s)付近")
        case .search:            ""
        }
    }
}

/// 過去の記録から候補を組み立てる。
/// SwiftData への問い合わせは呼び出し側でやり、ここには結果を渡す。
struct SuggestionEngine {

    /// 過去の記録（新しい順）から、路線 id と使用回数・最終使用日を集計したもの
    struct UsageStats {
        var count: Int = 0
        var lastUsed: Date = .distantPast
    }

    /// - Parameters:
    ///   - usage: 路線 id → 使用統計
    ///   - previousRecord: 直前の記録（30 分以内なら「続き」候補として最上位に）
    ///   - nearby: 位置から引いた路線（近い順）
    ///   - nearestStationName: 理由表示に使う最寄り駅名
    static func suggestions(usage: [String: UsageStats],
                            previousLineID: String?,
                            previousEndedAt: Date?,
                            nearby: [CatalogLine],
                            nearestStationName: String?,
                            catalog lineByID: [String: CatalogLine],
                            now: Date = .now,
                            limit: Int = 8) -> [LineSuggestion] {

        var result: [LineSuggestion] = []
        var seen = Set<String>()

        func append(_ line: CatalogLine, _ reason: LineSuggestion.Reason) {
            guard !seen.contains(line.id) else { return }
            seen.insert(line.id)
            result.append(LineSuggestion(line: line, reason: reason))
        }

        // 1. 直前の続き（30 分以内）
        if let previousLineID,
           let previousEndedAt,
           now.timeIntervalSince(previousEndedAt) < 30 * 60,
           let line = lineByID[previousLineID] {
            append(line, .continuation)
        }

        // 2. 使用履歴。回数と直近性を掛け合わせる
        let ranked = usage
            .compactMap { id, stats -> (CatalogLine, Double, Int)? in
                guard let line = lineByID[id] else { return nil }
                let days = max(1, now.timeIntervalSince(stats.lastUsed) / 86_400)
                // 半減期 30 日の減衰をかけた頻度スコア
                let score = Double(stats.count) * pow(0.5, days / 30)
                return (line, score, stats.count)
            }
            .sorted { $0.1 > $1.1 }

        for (line, _, count) in ranked.prefix(4) {
            append(line, count >= 3 ? .frequent(count: count) : .recent)
        }

        // 3. 近傍
        for line in nearby {
            guard result.count < limit else { break }
            append(line, .nearby(nearestStationName ?? String(localized: "現在地")))
        }

        return Array(result.prefix(limit))
    }
}

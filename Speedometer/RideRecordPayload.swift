import Foundation

// MARK: - 設定

enum ATConfig {
    /// レコードのコレクション名（NSID）。
    /// 現在は仮置き。自分が管理するドメインを取得したら、それを逆順にした名前に差し替える
    /// （例: speedometer.example.jp → jp.example.speedometer.ride）。
    /// 一度配布して書かれたレコードのコレクション名は後から変えられないので、配布前に必ず確定させる。
    static let rideCollection = "com.example.speedometer.ride"

    /// ハンドル解決のフォールバックに使う公開 AppView
    static let publicAppView = URL(string: "https://public.api.bsky.app")!
    /// did:plc の DID ドキュメントの取得先
    static let plcDirectory = URL(string: "https://plc.directory")!
    /// アプリパスワードの作成ページ（Bluesky アカウントの場合）
    static let appPasswordSettings = URL(string: "https://bsky.app/settings/app-passwords")!
}

// MARK: - レコード本体

/// lexicons/com.example.speedometer.ride.json に対応する公開レコード。
/// AT Protocol のデータモデルは浮動小数点数を扱えないため、数値はすべて整数にしている。
struct RideRecordPayload: Encodable {

    let type = ATConfig.rideCollection

    let vehicle: String
    let startedAt: String
    let endedAt: String
    let timeZone: String
    /// [mm/s]
    let maxSpeed: Int
    /// [m]
    let distance: Int
    /// [s]
    let elapsed: Int
    /// [s]
    let moving: Int
    let reliable: Bool
    let line: Line?
    let train: Train?
    let section: Section?
    let track: Track?
    let createdAt: String

    struct Line: Encodable {
        let name: String
        let `operator`: String?
    }

    struct Train: Encodable {
        let name: String?
        let number: Int?
        let serviceType: String?
        let rollingStock: String?
        let formation: String?

        var isEmpty: Bool {
            name == nil && number == nil && serviceType == nil
                && rollingStock == nil && formation == nil
        }
    }

    struct Section: Encodable {
        let from: String?
        let to: String?
    }

    struct Track: Encodable {
        let segments: [String]
        let trimmedRadius: Int
    }

    enum CodingKeys: String, CodingKey {
        case type = "$type"
        case vehicle, startedAt, endedAt, timeZone
        case maxSpeed, distance, elapsed, moving, reliable
        case line, train, section, track, createdAt
    }
}

extension RideRecordPayload {

    /// 端末の記録から公開レコードを組み立てる。
    /// メモと写真は個人的な内容なので載せない。
    @MainActor
    init(record: SpeedRecord, trackMode: TrackPublishMode, createdAt: Date) {
        vehicle = record.vehicle.rawValue
        startedAt = ATDateFormat.string(from: record.startedAt)
        endedAt = ATDateFormat.string(from: record.endedAt)
        timeZone = record.timeZoneIdentifier
        maxSpeed = Int((record.maxSpeedMPS * 1000).rounded())
        distance = Int(record.distanceMeters.rounded())
        elapsed = Int(record.elapsedSeconds.rounded())
        moving = Int(record.movingSeconds.rounded())
        reliable = record.isReliable
        self.createdAt = ATDateFormat.string(from: createdAt)

        line = record.lineName.map { Line(name: $0, operator: record.operatorName) }

        let train = Train(name: record.trainName,
                          number: record.trainNumber,
                          serviceType: record.serviceType,
                          rollingStock: record.rollingStock,
                          formation: record.formationCode)
        self.train = train.isEmpty ? nil : train

        if record.startStation != nil || record.endStation != nil {
            section = Section(from: record.startStation, to: record.endStation)
        } else {
            section = nil
        }

        if let publishable = TrackPrivacy.publishableTrack(for: record, mode: trackMode) {
            track = Track(segments: publishable.segments.map { Polyline.encode($0) },
                          trimmedRadius: Int(publishable.trimmedRadius.rounded()))
        } else {
            track = nil
        }
    }
}

// MARK: - 日時

/// AT Protocol の datetime 形式（RFC 3339、UTC、ミリ秒付き）
enum ATDateFormat {
    static func string(from date: Date) -> String {
        // 呼ばれるのは公開操作のときだけなので毎回作る（Swift 6 の並行性チェックを避ける）
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }
}

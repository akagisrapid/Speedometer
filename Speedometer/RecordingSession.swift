import CoreLocation
import Observation

/// ランカーブの 1 点。記録開始からの距離 [m] と、その地点の速度 [m/s]（平滑化前）
struct RunPoint: Codable, Sendable {
    let distance: Double
    let speed: Double
}

/// 記録区間のサマリー（すべて内部単位＝m/s, m, 秒）
struct SessionSummary: Codable, Sendable {
    let vehicle: Vehicle
    let startedAt: Date
    let endedAt: Date
    let maxSpeed: Double            // m/s
    let distance: Double            // m
    let elapsed: TimeInterval       // 記録開始〜終了の実時間
    let movingDuration: TimeInterval // 停車時間を除いた時間
    /// 測位が途切れていた合計時間。長いほど距離・平均の信頼度が下がる
    let dropoutDuration: TimeInterval
    /// 速度–距離曲線。測位 1 回につき 1 点
    var runCurve: [RunPoint] = []

    /// 停車時間を含む平均速度 [m/s]
    var averageSpeed: Double {
        guard elapsed > 0 else { return 0 }
        return distance / elapsed
    }

    /// 走行中のみの平均速度 [m/s]
    var movingAverageSpeed: Double {
        guard movingDuration > 0 else { return 0 }
        return distance / movingDuration
    }

    /// 距離・平均速度が信用できるか（測位欠損が全体の 25% 未満なら信頼）
    var isReliable: Bool {
        guard elapsed > 0 else { return false }
        return dropoutDuration / elapsed < 0.25
    }
}

/// シェア対象として何を出すか
enum SummaryMetric: String, CaseIterable, Identifiable {
    case maxSpeed
    case averageSpeed
    case movingAverageSpeed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .maxSpeed:           String(localized: "最高速度")
        case .averageSpeed:       String(localized: "平均速度")
        case .movingAverageSpeed: String(localized: "走行平均")
        }
    }

    func value(from summary: SessionSummary) -> Double {
        switch self {
        case .maxSpeed:           summary.maxSpeed
        case .averageSpeed:       summary.averageSpeed
        case .movingAverageSpeed: summary.movingAverageSpeed
        }
    }
}

@Observable
final class RecordingSession {

    let vehicle: Vehicle
    let startedAt: Date

    private(set) var maxSpeed: Double = 0
    private(set) var distance: Double = 0
    private(set) var movingDuration: TimeInterval = 0
    private(set) var dropoutDuration: TimeInterval = 0

    /// 記録中の座標列（間引き前）。保存時に TrackCodec.simplify で間引く
    private(set) var trackCoordinates: [CLLocationCoordinate2D] = []
    private(set) var runCurve: [RunPoint] = []

    /// 直近の有効測位。距離の積算に使う
    private var previousLocation: CLLocation?
    private var previousSpeed: Double = 0

    /// この秒数を超える間隔が空いたら測位欠損とみなし、距離の鎖を切る。
    /// トンネル区間をまたいで直線距離で繋ぐため長めに取る（新幹線対策）。
    private let maxBridgeInterval: TimeInterval = 60

    /// これ未満は「停車中」として走行時間に数えない [m/s]
    private let movingThreshold: Double = 0.8

    /// 物理的にありえない加速を弾くための上限 [m/s^2]
    private let maxPlausibleAcceleration: Double = 12.0

    init(vehicle: Vehicle, startedAt: Date = .now) {
        self.vehicle = vehicle
        self.startedAt = startedAt
    }

    var elapsed: TimeInterval { Date().timeIntervalSince(startedAt) }

    // MARK: 取り込み

    func ingest(location: CLLocation, validSpeed: Double) {
        defer {
            // 距離を積算し終えてから、その地点の速度として足す
            runCurve.append(RunPoint(distance: distance, speed: validSpeed))
            previousLocation = location
            previousSpeed = validSpeed
        }

        // 軌跡。水平精度の悪い点は地図上で暴れるので入れない
        if location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 {
            trackCoordinates.append(location.coordinate)
        }

        guard let prev = previousLocation else {
            // 最初のサンプル。最高速度だけ拾う
            maxSpeed = max(maxSpeed, validSpeed)
            return
        }

        let dt = location.timestamp.timeIntervalSince(prev.timestamp)
        guard dt > 0 else { return }

        if dt > maxBridgeInterval {
            // 長すぎる欠損。距離は繋がず、欠損時間として記録する
            dropoutDuration += dt
            return
        }

        // --- 最高速度 ---
        // 測位のはね上がりを加速度の妥当性で弾く
        let acceleration = abs(validSpeed - previousSpeed) / dt
        if acceleration <= maxPlausibleAcceleration || validSpeed <= previousSpeed {
            maxSpeed = max(maxSpeed, validSpeed)
        }

        // --- 距離 ---
        // 水平精度が悪いサンプルは距離に加えない（停車中の座標ドリフト対策）
        if location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 {
            let d = location.distance(from: prev)
            // 台形則との整合チェック：速度から予測される距離と大きく乖離したら採らない
            let predicted = (validSpeed + previousSpeed) / 2 * dt
            if d <= max(predicted * 2.0, 15.0) {
                distance += d
            } else {
                distance += predicted
            }
        }

        // --- 走行時間 ---
        if validSpeed >= movingThreshold || previousSpeed >= movingThreshold {
            movingDuration += dt
        }

        // 測位間隔が空いた分は欠損として計上（短い途切れも平均の分母補正に効く）
        if dt > 5 {
            dropoutDuration += dt
        }
    }

    // MARK: 集計

    /// その時点までの集計を返す。記録は止めない（記録中のシェアでも使う）
    func summary(at date: Date = .now) -> SessionSummary {
        SessionSummary(
            vehicle: vehicle,
            startedAt: startedAt,
            endedAt: date,
            maxSpeed: maxSpeed,
            distance: distance,
            elapsed: date.timeIntervalSince(startedAt),
            movingDuration: movingDuration,
            dropoutDuration: dropoutDuration,
            runCurve: runCurve
        )
    }
}

import CoreLocation
import Observation

/// 測位状態
enum FixState: Equatable {
    case notDetermined      // 権限未確認
    case denied
    case searching          // 有効な速度をまだ得ていない
    case tracking
    case lost               // 一度取れたが一定時間途切れている（トンネル等）
}

/// 1 サンプル分の測位結果
struct SpeedSample {
    let timestamp: Date
    let coordinate: CLLocationCoordinate2D
    let rawSpeed: Double        // m/s
    let smoothedSpeed: Double   // m/s
    let horizontalAccuracy: Double
    let speedAccuracy: Double
}

@Observable
final class SpeedTracker: NSObject, CLLocationManagerDelegate {

    // MARK: 公開状態

    private(set) var speed: Double = 0            // 平滑化後 [m/s]
    private(set) var rawSpeed: Double = 0         // 生値 [m/s]
    private(set) var fixState: FixState = .notDetermined
    private(set) var lastSample: SpeedSample?

    /// 記録セッション（nil なら記録していない）
    var session: RecordingSession?

    var profile: VehicleProfile = .car {
        didSet {
            guard profile.vehicle != oldValue.vehicle else { return }
            manager.activityType = profile.activityType
            smoothed = nil   // プロファイル変更時は平滑化状態をリセット
        }
    }

    // MARK: 内部

    private let manager = CLLocationManager()
    private var smoothed: Double?
    private var staleTimer: Timer?

    /// この秒数だけ有効な測位が来なければ .lost にする
    private let staleThreshold: TimeInterval = 4.0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = profile.activityType
        manager.pausesLocationUpdatesAutomatically = false
    }

    // MARK: 制御

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            fixState = .denied
        default:
            beginUpdates()
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        staleTimer?.invalidate()
        staleTimer = nil
        speed = 0
        rawSpeed = 0
        smoothed = nil
        fixState = .searching
    }

    private func beginUpdates() {
        if fixState == .notDetermined || fixState == .denied {
            fixState = .searching
        }
        manager.startUpdatingLocation()
        scheduleStaleTimer()
    }

    private func scheduleStaleTimer() {
        staleTimer?.invalidate()
        staleTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, let last = lastSample else { return }
            if Date().timeIntervalSince(last.timestamp) > staleThreshold,
               fixState == .tracking {
                fixState = .lost
                // 値は最後の表示のまま保持し、UI 側で「測位ロスト」を出す
            }
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            beginUpdates()
        case .denied, .restricted:
            fixState = .denied
        case .notDetermined:
            fixState = .notDetermined
        @unknown default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        ingest(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown は一時的なので無視してよい
        guard (error as? CLError)?.code != .locationUnknown else { return }
        fixState = .lost
    }

    // MARK: 速度処理

    private func ingest(_ location: CLLocation) {
        // 1. 妥当性チェック
        //    speed が負 = 無効、speedAccuracy が負 = 速度精度不明
        guard location.speed >= 0, location.speedAccuracy >= 0 else { return }

        // 2. 精度が極端に悪いサンプルは捨てる
        //    高速域ほど許容を広げないと新幹線でサンプルが枯れる
        let accuracyLimit = max(3.0, profile.noiseFloor * 3.0)
        guard location.speedAccuracy <= accuracyLimit else { return }

        // 3. ノイズフロア以下は 0 に丸める（停車中の微小値対策）
        let raw = location.speed < profile.noiseFloor ? 0 : location.speed

        // 4. 指数移動平均で平滑化
        let alpha = profile.smoothingAlpha
        let next: Double
        if let prev = smoothed {
            next = prev + alpha * (raw - prev)
        } else {
            next = raw
        }
        smoothed = next

        let sample = SpeedSample(
            timestamp: location.timestamp,
            coordinate: location.coordinate,
            rawSpeed: raw,
            smoothedSpeed: next,
            horizontalAccuracy: location.horizontalAccuracy,
            speedAccuracy: location.speedAccuracy
        )

        rawSpeed = raw
        speed = next
        lastSample = sample
        fixState = .tracking

        // 5. 記録中ならセッションに流す
        //    記録には平滑化前の raw を渡す。最高速度に平滑化をかけると
        //    実際のピークより低く出てしまうため。
        session?.ingest(location: location, validSpeed: raw)
    }
}

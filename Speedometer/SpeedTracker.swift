import CoreLocation
import Observation

/// 測位状態
enum FixState: Equatable {
  case notDetermined  // 権限未確認
  case denied
  case searching  // 有効な速度をまだ得ていない
  case tracking
  case lost  // 一度取れたが一定時間途切れている（トンネル等）
}

/// 1 サンプル分の測位結果
struct SpeedSample {
  let timestamp: Date
  let coordinate: CLLocationCoordinate2D
  let rawSpeed: Double  // m/s
  let smoothedSpeed: Double  // m/s
  let horizontalAccuracy: Double
  let speedAccuracy: Double
}

@Observable
final class SpeedTracker: NSObject, CLLocationManagerDelegate {

  // MARK: 公開状態

  private(set) var speed: Double = 0  // 平滑化後 [m/s]
  private(set) var rawSpeed: Double = 0  // 生値 [m/s]
  /// 加速度 [m/s²]。表示専用（raw の差分を EMA で平滑化）
  private(set) var acceleration: Double = 0
  private(set) var fixState: FixState = .notDetermined
  private(set) var lastSample: SpeedSample?

  /// 記録セッション（nil なら記録していない）。前回の記録が途中で終了されていたら続きから
  var session: RecordingSession? = RecordingSession.restore() {
    didSet { sessionChanged() }
  }

  /// 記録中は後ろに回しても測位を続ける（画面上部に位置情報の表示が出るので、記録中だと分かる）
  private func sessionChanged() {
    manager.allowsBackgroundLocationUpdates = session != nil
    manager.showsBackgroundLocationIndicator = true
    if let session { session.saveCheckpoint() } else { RecordingSession.clearCheckpoint() }
  }

  var profile: VehicleProfile = .car {
    didSet {
      guard profile.vehicle != oldValue.vehicle else { return }
      manager.activityType = profile.activityType
      smoothed = nil  // プロファイル変更時は平滑化状態をリセット
      prevRaw = nil
      acceleration = 0
    }
  }

  // MARK: 内部

  private let manager = CLLocationManager()
  private var smoothed: Double?
  /// 加速度計算用の直前の raw 速度と時刻
  private var prevRaw: (speed: Double, time: Date)?
  /// GPS の跳ね上がりで加速度が暴れないよう上限を設ける（PROJECT.md 4-2 と同じ 12 m/s²）
  private let maxAcceleration: Double = 12
  /// これより短い間隔の測位は加速度の計算に使わない [秒]。GPS はおおむね 1 秒間隔
  private let minAccelerationInterval: TimeInterval = 0.5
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
    manager.allowsBackgroundLocationUpdates = session != nil
    manager.showsBackgroundLocationIndicator = true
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
    prevRaw = nil
    acceleration = 0
    fixState = .searching
    try? logHandle?.close()
    logHandle = nil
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
        fixState == .tracking
      {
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

  func locationManager(
    _ manager: CLLocationManager,
    didUpdateLocations locations: [CLLocation]
  ) {
    // 測位はまとめて届くことがある（処理が詰まったとき・ロスト明け）。
    // 最後の 1 点だけ使うと間の点が抜け、距離・最高速度・ランカーブが粗くなる
    locations.forEach { log($0); ingest($0) }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // kCLErrorLocationUnknown は一時的なので無視してよい
    guard (error as? CLError)?.code != .locationUnknown else { return }
    fixState = .lost
  }

  // MARK: 測位ログ（開発用）

  /// 設定で有効にすると、届いた測位をフィルタにかける前にすべて CSV に書く。
  /// 平滑化や最高速度のしきい値を実走のデータで決めるため。
  /// 書き出し先は Documents/GPSLog（ファイル App から見える）。start から stop までで 1 ファイル
  static let logEnabledKey = "gpsLog"
  private var logHandle: FileHandle?

  private func log(_ l: CLLocation) {
    guard UserDefaults.standard.bool(forKey: Self.logEnabledKey) else { return }
    if logHandle == nil { logHandle = Self.openLog() }
    let line = [
      l.timestamp.timeIntervalSince1970, l.coordinate.latitude, l.coordinate.longitude,
      l.altitude, l.horizontalAccuracy, l.speed, l.speedAccuracy, l.course, l.courseAccuracy,
    ].map { "\($0)" }.joined(separator: ",") + ",\(profile.vehicle.rawValue)\n"
    try? logHandle?.write(contentsOf: Data(line.utf8))
  }

  private static func openLog() -> FileHandle? {
    let dir = URL.documentsDirectory.appending(path: "GPSLog")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")  // ファイル名用。表示には使わない
    f.dateFormat = "yyyyMMdd-HHmmss"
    let url = dir.appending(path: f.string(from: .now) + ".csv")
    let header = "time,lat,lon,alt,h_acc,speed,speed_acc,course,course_acc,vehicle\n"
    guard FileManager.default.createFile(atPath: url.path(), contents: Data(header.utf8)),
      let h = try? FileHandle(forWritingTo: url)
    else { return nil }
    _ = try? h.seekToEnd()
    return h
  }

  // MARK: 速度処理

  private func ingest(_ location: CLLocation) {
    // 1. 妥当性チェック
    //    speed が負 = 無効、speedAccuracy が負 = 速度精度不明
    #if targetEnvironment(simulator)
      // simctl の擬似位置は speedAccuracy が常に -1 なので、シミュレータでは精度を問わない
      guard location.speed >= 0 else { return }
    #else
      guard location.speed >= 0, location.speedAccuracy >= 0 else { return }
    #endif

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

    // 4b. 加速度。raw の差分 ÷ 時間を、速度と同じ係数で平滑化する。
    //     測位ロスト明けなど間隔が空いたときは差分を取らずに測り直す。
    //     間隔が短すぎる測位は差分が跳ねるので使わず、基準も更新しない
    //     （次の測位で、基準から十分な間隔を取って差分を取る）
    if let prev = prevRaw {
      let dt = location.timestamp.timeIntervalSince(prev.time)
      if dt > staleThreshold {
        acceleration = 0
        prevRaw = (raw, location.timestamp)
      } else if dt >= minAccelerationInterval {
        let a = min(max((raw - prev.speed) / dt, -maxAcceleration), maxAcceleration)
        acceleration += alpha * (a - acceleration)
        prevRaw = (raw, location.timestamp)
      }
    } else {
      prevRaw = (raw, location.timestamp)
    }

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

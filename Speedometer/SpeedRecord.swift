import CoreLocation
import Foundation
import SwiftData

// MARK: - 記録本体

@Model
final class SpeedRecord {

  // --- 識別 ---
  var id: UUID = UUID()
  var createdAt: Date = Date.now

  // --- 時刻 ---
  /// 記録開始・終了（UTC。表示時にタイムゾーンを適用する）
  var startedAt: Date = Date.now
  var endedAt: Date = Date.now
  /// 記録時の現地タイムゾーン識別子。海外乗車の記録が壊れないよう必ず保存する
  var timeZoneIdentifier: String = TimeZone.current.identifier

  // --- 速度・距離（すべて内部単位 m/s, m, 秒）---
  var maxSpeedMPS: Double = 0
  var distanceMeters: Double = 0
  var elapsedSeconds: Double = 0
  var movingSeconds: Double = 0
  var dropoutSeconds: Double = 0

  // --- 乗り物 ---
  var vehicleRaw: String = Vehicle.train.rawValue

  // --- 路線（自動判定 + ユーザー訂正）---
  /// 表示に使う路線名。判定結果かユーザー入力かは lineSource で区別
  var lineName: String?
  var operatorName: String?
  /// 判定の確信度 0...1。ユーザーが確定させたら 1.0
  var lineConfidence: Double = 0
  var lineSourceRaw: String = FieldSource.unknown.rawValue

  // --- 列車（手入力）---
  /// 「のぞみ」「はやぶさ」など
  var trainName: String?
  /// 号数。「301号」の 301
  var trainNumber: Int?
  /// 「特急」「快速」「各駅停車」など
  var serviceType: String?
  /// 「N700S」「E5系」など。車両形式で記録を括れるようにする
  var rollingStock: String?
  /// 編成番号（「J20」など）。撮り鉄なら記録したい人がいる
  var formationCode: String?

  // --- 駅 ---
  var startStation: String?
  var endStation: String?

  // --- 軌跡 ---
  /// 間引き済みの座標列。地図描画に使う
  var trackData: Data?
  /// ランカーブ（RunCurveCodec）。この機能より前の記録は nil
  var runCurveData: Data?

  // --- 写真 ---
  /// PHAsset のローカル識別子。画像本体はフォトライブラリに置いたまま参照する
  var photoAssetIdentifiers: [String] = []

  // --- メモ ---
  var note: String?


  init(summary: SessionSummary, track: [CLLocationCoordinate2D]) {
    self.startedAt = summary.startedAt
    self.endedAt = summary.endedAt
    self.timeZoneIdentifier = TimeZone.current.identifier
    self.maxSpeedMPS = summary.maxSpeed
    self.distanceMeters = summary.distance
    self.elapsedSeconds = summary.elapsed
    self.movingSeconds = summary.movingDuration
    self.dropoutSeconds = summary.dropoutDuration
    self.vehicleRaw = summary.vehicle.rawValue
    self.trackData = TrackCodec.encode(track)
    self.runCurveData = RunCurveCodec.encode(summary.runCurve)
  }

  // MARK: 派生値

  var vehicle: Vehicle {
    get { Vehicle(rawValue: vehicleRaw) ?? .train }
    set { vehicleRaw = newValue.rawValue }
  }

  var lineSource: FieldSource {
    get { FieldSource(rawValue: lineSourceRaw) ?? .unknown }
    set { lineSourceRaw = newValue.rawValue }
  }

  var timeZone: TimeZone {
    TimeZone(identifier: timeZoneIdentifier) ?? .current
  }

  /// 記録時のタイムゾーンで日時を表示する（海外乗車の記録がずれないように）。
  func formattedDate(_ date: Date) -> String {
    var style = Date.FormatStyle.dateTime.year().month().day().hour().minute()
    style.timeZone = timeZone
    return date.formatted(style)
  }

  var track: [CLLocationCoordinate2D] {
    guard let trackData else { return [] }
    return TrackCodec.decode(trackData)
  }

  var runCurve: [RunPoint] {
    runCurveData.map(RunCurveCodec.decode) ?? []
  }

  var averageSpeedMPS: Double {
    elapsedSeconds > 0 ? distanceMeters / elapsedSeconds : 0
  }

  var movingAverageSpeedMPS: Double {
    movingSeconds > 0 ? distanceMeters / movingSeconds : 0
  }

  var isReliable: Bool {
    elapsedSeconds > 0 && dropoutSeconds / elapsedSeconds < 0.25
  }

  /// 「のぞみ301号」形式。号数がなければ列車名のみ
  var trainLabel: String? {
    guard let trainName else { return nil }
    if let trainNumber {
      return String(localized: "\(trainName)\(trainNumber)号")
    }
    return trainName
  }

  /// 「東京 → 新大阪」形式
  var sectionLabel: String? {
    switch (startStation, endStation) {
    case (let s?, let e?): "\(s) → \(e)"
    case (let s?, nil): "\(s) →"
    case (nil, let e?): "→ \(e)"
    default: nil
    }
  }
}

/// 各フィールドの由来。自動判定とユーザー確定を区別し、
/// 自動値は後から再判定で上書きしてよいが、ユーザー値は絶対に上書きしない。
enum FieldSource: String, Codable, Sendable {
  case unknown
  case detected  // 自動判定
  case learned  // 過去の訂正履歴から推定
  case userEdited  // ユーザーが確定
}

// MARK: - ランカーブのエンコード

/// 1 点 8 バイト（距離 m・速度 m/s を Float32）。1 秒 1 点で 2 時間乗っても 60KB 弱
enum RunCurveCodec {

  static func encode(_ points: [RunPoint]) -> Data {
    var data = Data(capacity: points.count * 8)
    for p in points {
      var d = Float32(p.distance)
      var v = Float32(p.speed)
      withUnsafeBytes(of: &d) { data.append(contentsOf: $0) }
      withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
    return data
  }

  static func decode(_ data: Data) -> [RunPoint] {
    data.withUnsafeBytes { buffer in
      (0..<buffer.count / 8).map { i in
        RunPoint(
          distance: Double(buffer.loadUnaligned(fromByteOffset: i * 8, as: Float32.self)),
          speed: Double(buffer.loadUnaligned(fromByteOffset: i * 8 + 4, as: Float32.self)))
      }
    }
  }
}

// MARK: - 軌跡のエンコード

/// 座標列を固定長バイナリに詰める。JSON より小さく、SwiftData の Data に収まる。
/// 1 点 8 バイト（緯度経度を 1e-5 度精度の Int32 で持つ ≒ 約 1m 精度）
enum TrackCodec {

  static func encode(_ coordinates: [CLLocationCoordinate2D]) -> Data {
    var data = Data(capacity: coordinates.count * 8)
    for c in coordinates {
      var lat = Int32((c.latitude * 100_000).rounded())
      var lon = Int32((c.longitude * 100_000).rounded())
      withUnsafeBytes(of: &lat) { data.append(contentsOf: $0) }
      withUnsafeBytes(of: &lon) { data.append(contentsOf: $0) }
    }
    return data
  }

  static func decode(_ data: Data) -> [CLLocationCoordinate2D] {
    var result: [CLLocationCoordinate2D] = []
    result.reserveCapacity(data.count / 8)
    data.withUnsafeBytes { buffer in
      let count = buffer.count / 8
      for i in 0..<count {
        let lat = buffer.loadUnaligned(fromByteOffset: i * 8, as: Int32.self)
        let lon = buffer.loadUnaligned(fromByteOffset: i * 8 + 4, as: Int32.self)
        result.append(
          CLLocationCoordinate2D(
            latitude: Double(lat) / 100_000,
            longitude: Double(lon) / 100_000))
      }
    }
    return result
  }

  /// Douglas-Peucker で間引く。1 時間の新幹線乗車で数千点になるので必須。
  static func simplify(
    _ coordinates: [CLLocationCoordinate2D],
    toleranceMeters: Double = 20
  ) -> [CLLocationCoordinate2D] {
    guard coordinates.count > 2 else { return coordinates }

    func perpendicularDistance(
      _ p: CLLocationCoordinate2D,
      _ a: CLLocationCoordinate2D,
      _ b: CLLocationCoordinate2D
    ) -> Double {
      // 局所的に平面近似（数十 km 程度なら十分）
      let mLat = 111_320.0
      let mLon = 111_320.0 * cos(a.latitude * .pi / 180)
      let ax = 0.0
      let ay = 0.0
      let bx = (b.longitude - a.longitude) * mLon
      let by = (b.latitude - a.latitude) * mLat
      let px = (p.longitude - a.longitude) * mLon
      let py = (p.latitude - a.latitude) * mLat

      let dx = bx - ax
      let dy = by - ay
      let lengthSq = dx * dx + dy * dy
      guard lengthSq > 0 else { return hypot(px, py) }
      let t = max(0, min(1, (px * dx + py * dy) / lengthSq))
      return hypot(px - dx * t, py - dy * t)
    }

    func recurse(_ slice: ArraySlice<CLLocationCoordinate2D>) -> [CLLocationCoordinate2D] {
      guard let first = slice.first, let last = slice.last, slice.count > 2 else {
        return Array(slice)
      }
      var maxDist = 0.0
      var index = slice.startIndex
      for i in (slice.startIndex + 1)..<(slice.endIndex - 1) {
        let d = perpendicularDistance(slice[i], first, last)
        if d > maxDist {
          maxDist = d
          index = i
        }
      }
      guard maxDist > toleranceMeters else { return [first, last] }
      let left = recurse(slice[slice.startIndex...index])
      let right = recurse(slice[index..<slice.endIndex])
      return left.dropLast() + right
    }

    return recurse(coordinates[...])
  }
}

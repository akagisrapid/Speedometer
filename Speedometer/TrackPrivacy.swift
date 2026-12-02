import CoreLocation
import Foundation

// MARK: - 経路の公開方法

/// 公開時に経路をどう扱うか。公開画面でユーザーが選ぶ。
/// AT Protocol のデータは公開され、ファイアホース経由で複製されるため、
/// 一度出した座標は取り消せない前提で決める。
enum TrackPublishMode: String, CaseIterable, Identifiable {
    /// 経路を載せない
    case none
    /// 始点・終点の周囲を削る
    case trimmed
    /// 削らずにそのまま載せる
    case full

    var id: Self { self }

    /// 端点を削る半径の範囲 [m]。記録ごとにこの中の乱数で決める
    static let trimRadiusRange: ClosedRange<Double> = 400...800

    /// 公開画面を初めて開いたときの選択
    static func defaultMode(for vehicle: Vehicle) -> TrackPublishMode {
        switch vehicle {
        case .train, .shinkansen:
            // 乗降駅は公共の場所で、削ると「どこからどこまで乗ったか」という記録の意味が失われる
            .full
        case .bicycle, .motorcycle, .car:
            // 自宅・勤務先から出発することが多い。
            // 車は明示の指定がなかったが、自宅のガレージから出る前提で削る側に倒している
            .trimmed
        }
    }

    var label: String {
        switch self {
        case .none: String(localized: "含めない")
        case .trimmed: String(localized: "端点を削る")
        case .full: String(localized: "そのまま")
        }
    }
}

// MARK: - 公開用の経路

struct PublishableTrack {
    /// 連続する区間ごとの座標列。削った範囲で途切れるので複数になりうる
    let segments: [[CLLocationCoordinate2D]]
    /// 削った半径 [m]。削っていなければ 0
    let trimmedRadius: Double

    var isEmpty: Bool { segments.isEmpty }
}

enum TrackPrivacy {

    /// 1 区間あたりの点数上限。超えたら許容誤差を広げて間引き直す。
    /// レコードのサイズを抑えるためで、新幹線で数時間乗っても収まる値にしてある
    static let maxPointsPerSegment = 2_000

    /// 記録から公開してよい経路を作る。公開できる点が残らなければ nil
    @MainActor
    static func publishableTrack(for record: SpeedRecord,
                                 mode: TrackPublishMode) -> PublishableTrack? {
        let track = record.track
        guard track.count >= 2 else { return nil }

        let segments: [[CLLocationCoordinate2D]]
        let radius: Double

        switch mode {
        case .none:
            return nil
        case .full:
            segments = [track]
            radius = 0
        case .trimmed:
            radius = record.trimRadiusMeters ?? TrackPublishMode.trimRadiusRange.lowerBound
            segments = trimEnds(track, radius: radius)
        }

        let reduced = segments
            .map { reduce($0) }
            .filter { $0.count >= 2 }

        guard !reduced.isEmpty else { return nil }
        return PublishableTrack(segments: reduced, trimmedRadius: radius)
    }

    /// 端点を削る半径をまだ決めていなければ決める。
    /// プレビュー表示の前に呼び、以後同じ値を使い続ける。
    /// 公開し直すたびに半径を変えると、小さい半径のときに削れていた点が出てしまう
    @MainActor
    static func assignTrimRadiusIfNeeded(to record: SpeedRecord) {
        guard record.trimRadiusMeters == nil else { return }
        // 乗り物を問わず決めておく。電車でも削る方を選べるため
        record.trimRadiusMeters = Double.random(in: TrackPublishMode.trimRadiusRange)
    }

    /// 始点・終点から半径 radius 以内の点を除き、残りを連続区間に分ける。
    /// 途中で自宅付近を通過した場合もその部分は消える
    static func trimEnds(_ track: [CLLocationCoordinate2D],
                         radius: Double) -> [[CLLocationCoordinate2D]] {
        guard let first = track.first, let last = track.last else { return [] }
        let start = CLLocation(latitude: first.latitude, longitude: first.longitude)
        let end = CLLocation(latitude: last.latitude, longitude: last.longitude)

        var segments: [[CLLocationCoordinate2D]] = []
        var current: [CLLocationCoordinate2D] = []

        for point in track {
            let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
            let isNearEnd = location.distance(from: start) < radius
                         || location.distance(from: end) < radius
            if isNearEnd {
                if current.count >= 2 { segments.append(current) }
                current = []
            } else {
                current.append(point)
            }
        }
        if current.count >= 2 { segments.append(current) }
        return segments
    }

    private static func reduce(_ segment: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var result = segment
        var tolerance = 20.0
        while result.count > maxPointsPerSegment && tolerance < 1_000 {
            tolerance *= 2
            result = TrackCodec.simplify(segment, toleranceMeters: tolerance)
        }
        return result
    }
}

// MARK: - Encoded Polyline

/// Google の Encoded Polyline Algorithm（精度 1e-5 度 ≒ 約 1m）。
/// AT Protocol のデータモデルは浮動小数点数を扱えないので、座標は文字列にして載せる。
/// 地図ライブラリの多くがそのままデコードできる形式なので、他のアプリからも読みやすい。
enum Polyline {

    static func encode(_ coordinates: [CLLocationCoordinate2D], precision: Double = 1e5) -> String {
        var scalars = String.UnicodeScalarView()
        var previousLat = 0
        var previousLon = 0

        for c in coordinates {
            let lat = Int((c.latitude * precision).rounded())
            let lon = Int((c.longitude * precision).rounded())
            append(lat - previousLat, to: &scalars)
            append(lon - previousLon, to: &scalars)
            previousLat = lat
            previousLon = lon
        }
        return String(scalars)
    }

    private static func append(_ value: Int, to scalars: inout String.UnicodeScalarView) {
        var v = value < 0 ? ~(value << 1) : (value << 1)
        while v >= 0x20 {
            scalars.append(Unicode.Scalar(UInt8((0x20 | (v & 0x1f)) + 63)))
            v >>= 5
        }
        scalars.append(Unicode.Scalar(UInt8(v + 63)))
    }
}

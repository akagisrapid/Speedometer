# Speedoshare（コードネーム Speedometer）— セットアップと設計メモ

対象: iOS 17+ / Swift 5.9+ / SwiftUI

## ファイル構成

| ファイル | 役割 |
|---|---|
| `SpeedUnit.swift` | 単位定義・変換・ロケール既定値・書式 |
| `VehicleProfile.swift` | 乗り物ごとのスケールとテーマ（**新しい乗り物はここに足すだけ**） |
| `SpeedTracker.swift` | CoreLocation ラッパー・平滑化・測位ロスト検出 |
| `RecordingSession.swift` | 区間記録（最高速度・距離・平均） |
| `AnalogGaugeView.swift` | Canvas による計器描画（全乗り物共通） |
| `ShareCard.swift` | シェア画像の合成と PNG 書き出し |
| `SpeedometerScreen.swift` | メイン画面・記録結果シート |

UI 層に依存するのは下 3 つだけなので、将来 Flutter や KMP に移す場合は
上 4 つのロジックを移植すれば済みます。

## Info.plist に必要なキー

```
NSLocationWhenInUseUsageDescription
  → 走行中の速度を計測するために位置情報を使用します。
NSPhotoLibraryUsageDescription
  → シェア画像に添付する写真を選択するために使用します。
```

バックグラウンドでも記録を続けるなら、Signing & Capabilities で
Background Modes → Location updates を有効にし、
`manager.allowsBackgroundLocationUpdates = true` と
`showsBackgroundLocationIndicator = true` を追加してください。

## 設計上の要点

### 単位はダイヤルごと持つ
mph は km/h の換算値ではなく独立したスケールを定義しています
（新幹線 400 km/h ↔ 250 mph）。ラベルだけ差し替えると
「248.5」のような目盛りになって計器として破綻します。

### 記録値は m/s で保存
`SessionSummary` は m/s / m / 秒 で保持。表示直前にだけ変換するので、
後から単位を切り替えても過去の記録が壊れません。
`Codable` 準拠済みなので、そのまま永続化に回せます。

### 最高速度には平滑化をかけない
`SpeedTracker` は表示用に EMA をかけますが、`RecordingSession` には
平滑化前の値を渡しています。平滑化した値でピークを取ると
実際の最高速度より必ず低く出ます。
代わりに加速度の妥当性チェック（12 m/s² 上限）で測位の跳ね上がりを弾いています。

### 平均速度は距離 ÷ 時間
速度サンプルの単純平均は、測位間隔がばらつくと嘘になります。
停車時間を含む `averageSpeed` と、含まない `movingAverageSpeed` の
両方を出して、シェア時にユーザーが選べるようにしています。

### 新幹線特有の問題
- トンネルで測位が完全に切れます。`maxBridgeInterval = 60秒` までは
  前後の座標を直線で繋いで距離を積算し、それ以上は鎖を切って欠損時間に計上します
- 欠損が全体の 25% を超えたら `isReliable = false` になり、
  シェア画像に「欠損あり」が表示されます
- 車体が金属なので窓際でないと測位が安定しません。UI で一言案内すると親切です
- 高速域は `speedAccuracy` が悪化しやすいので、精度の足切りを
  `noiseFloor * 3` として乗り物ごとに緩めています

### 針の質感
`needleResponse` と `smoothingAlpha` を乗り物ごとに変えています。
自転車は軽くキビキビ（0.20 / 0.45）、新幹線は最も重い（0.55 / 0.18）。
実車の針の挙動差はここで出るので、実走しながら調整してください。

## i18n の残タスク

- `String(localized:)` を使っているので、String Catalog（`.xcstrings`）を
  追加すれば抽出できます
- 速度の読み上げ（VoiceOver）は `accessibleName` を使用済み
- 距離は `UnitLength` + `MeasurementFormatter` 経由なのでロケール対応済み
- 数字は `.formatted(.number)` なのでアラビア数字圏なども自動対応

## 次にやると効くこと

1. **Live Activity / Dynamic Island** — 走行中の速度をロック画面に出す。
   このアプリで最も差別化になる部分で、Swift ネイティブだから安く作れます
2. **watchOS 版** — 自転車・バイクで手元表示
3. **記録の永続化** — SwiftData で `SessionSummary` を保存し、履歴一覧を作る
4. **区間の地図表示** — 記録中の座標を保持して MapKit のポリラインに
   （SunPosWeather の MapKit まわりが流用できます）

# Speedometer

乗り物の速度を GPS で計測し、乗り物ごとに雰囲気の違うアナログ速度計で表示し、記録・シェアする iOS アプリ。
**速度計としての機能が最優先。** 記録・AT Protocol への公開・路線入力は、速度計の上に載る付加機能として扱う。

企画・設計の詳細と、なぜそう決めたかは `docs/PROJECT.md` にある。設計判断に迷ったら先に読むこと。

## 現状

- Swift ファイル 18 本はシミュレータ向けにビルドが通る（警告なし）。ただしシミュレータでも実機でも、まだ一度も起動していない
- Xcode プロジェクトは `project.yml`（XcodeGen）から生成する
- 実機・実走での確認は未実施（GPS 平滑化、針の重さ、AT Protocol への書き込み）

## ビルド

```sh
brew install xcodegen          # 未導入なら
xcodegen generate
xcodebuild -project Speedometer.xcodeproj -scheme Speedometer \
  -destination 'generic/platform=iOS Simulator' build
```

ビルドだけなら generic でよい（SDK と同じ iOS のシミュレータが無くても通る）。シミュレータで起動するときは `xcrun simctl list devices available` で名前を確認して `platform=iOS Simulator,name=<名前>` を指定する。
ファイルを追加・削除したら `xcodegen generate` をやり直す。`.xcodeproj` と `Speedometer/Info.plist` は生成物なのでコミットしない（Info.plist の中身は `project.yml` の `info:` に書く）。

## 技術スタック

- iOS 17+ / SwiftUI / SwiftData / CoreLocation / MapKit
- 外部パッケージなし（AT Protocol も `URLSession` で自前実装。理由は PROJECT.md 8章）
- 国土数値情報 N02 から駅データを作る Python スクリプト（`catalog/`）

## 構成

```
Speedometer/            アプリ本体
  SpeedometerApp        エントリ・タブ（速度計／記録／設定）
  SpeedUnit             km/h・mph。内部は常に m/s
  VehicleProfile        乗り物ごとのスケール・配色・針の重さ・平滑化係数
  SpeedTracker          CoreLocation・EMA 平滑化・測位ロスト検出
  RecordingSession      区間記録（最高速度・距離・軌跡）
  AnalogGaugeView       Canvas による計器描画（縦向き。全乗り物共通の 1 エンジン）
  ShinkansenPanelView   新幹線の運転台風パネル（着せ替え「運転台」。横向き限定）
  ShareCard             シェア画像の合成
  SpeedRecord           SwiftData モデル
  TrackPrivacy          公開時の経路の端点トリミング・Polyline
  RideRecordPayload     AT Protocol に書くレコードの型
  ATProtoClient         XRPC・ハンドル解決・セッション・公開/取消
  PublishSheet / AccountSettingsView / Record*View   UI
lexicons/               AT Protocol のレコード定義（NSID は仮）
catalog/                路線カタログの種と生成スクリプト
docs/                   設計資料
```

## 守ること

### 速度・単位
- 速度・距離・時間は**内部で m/s・m・秒**。表示直前にだけ `SpeedUnit` で変換する。保存データに表示単位を混ぜない
- mph はラベル差し替えでなく `VehicleProfile` の別スケール（400km/h ↔ 250mph）
- **最高速度には平滑化前の値を使う**。`SpeedTracker` の EMA は表示専用。記録側には raw を渡す
- 平均速度は**距離 ÷ 時間**。速度サンプルの平均にしない

### 乗り物ごとの差
- 縦向きの計器（`AnalogGaugeView` / `DigitalGaugeView`）は全乗り物共通。差は `VehicleProfile` の値で表し、乗り物ごとに View を分岐させない
- 乗り物ごとに実物の計器を模した専用 View を持ってよい（例：`ShinkansenPanelView`）。自動では切り替えず、表示の着せ替え（`GaugeStyle.cab`「運転台」）としてユーザーが選ぶ。現状は横向き（`verticalSizeClass == .compact`）かつ専用 View がある乗り物でだけ選べ、それ以外ではアナログで表示する
- 時代の計器（`GaugeStyle.heisei` など）も着せ替えとして選ぶ。縦横どちらでも選べ、丸い計器は `AnalogGaugeView` に別の `VehicleProfile`（テーマ）を渡して描く。軸は時代、中身は日本の計器（PROJECT.md 1章）
- 専用 View でも速度は `SpeedTracker` の値をそのまま使い、単位変換は `SpeedUnit` を通す（平滑化や単位を View 側で持たない）
- `CLLocationManager.activityType` は乗り物に連動させる（精度に効く）

### AT Protocol
- **端末の SwiftData が正**。AT Protocol はユーザーが選んだ記録だけを書き出す公開先。速度計と記録はサインインなし・オフラインで完結すること
- AT Protocol のデータは**すべて公開**され、消しても他所の複製は消せない。公開する内容を増やす変更は慎重に
- 公開しないもの：**メモ・写真**
- 経路：公開画面で「そのまま／端点を削る／含めない」を選ぶ（`TrackPublishMode`）。初期値は電車・新幹線がそのまま、自転車・バイク・車が削る。削るときは始点終点から半径 400〜800m。**半径は記録ごとに乱数で決めて保存し、再公開でも同じ値を使う**（固定半径だと自宅を割り出せる）
- レコードの数値は**整数のみ**（データモデルが浮動小数点数を扱えない）。速度は mm/s、座標は Encoded Polyline 文字列
- NSID は仮の `com.example.speedometer.ride`（`ATConfig.rideCollection`）。**動作確認はテスト用アカウントで行う**。本番アカウントに仮 NSID のレコードを書かない
- 認証は現在 App Password。配布前に OAuth へ移行する（`ATAccount` の中だけ差し替える設計）

### UI
- 走行中（2.5 m/s 以上）はシェア操作を無効にする
- シェアボタンを押した瞬間の値で `ShareSnapshot` を固定する
- 時刻は記録時のタイムゾーン（`SpeedRecord.timeZoneIdentifier`）で表示する
- 文字列は `String(localized:)` で書く（i18n 前提）
- 日付・数値の書式は端末の言語設定に従う（Info.plist の `CFBundleAllowMixedLocalizations`）。書式に `Locale` を固定しない

### 路線・列車
- 路線名・列車名は**手入力が主**。候補は入力補助で、自動判定はしない
- 車両形式はカタログに持たない。ユーザー入力の蓄積から候補を出す

## 次の作業

1. シミュレータで起動確認（SDK と同じ iOS のシミュレータランタイムが必要）
2. `AnalogGaugeView` の Preview で新幹線・在来線の針とラベル位置を確認
3. 実機で速度計を動かし、平滑化と針の重さを調整
4. 区間記録 → 一覧に保存されるところまで確認
5. テスト用アカウントで AT Protocol への公開 → 更新 → 取り消しを確認
6. N02 で `catalog/build_catalog.py` を実行し、`RecordDetailsEditor` を接続

未着手・要検証の一覧は `docs/PROJECT.md` 6章。

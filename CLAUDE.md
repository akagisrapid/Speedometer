# Speedoshare（コードネーム Speedometer）

乗り物の速度を GPS で計測し、乗り物ごとに雰囲気の違うアナログ速度計で表示し、記録・シェアする iOS アプリ。
**速度計としての機能が最優先。** 記録・路線入力は、速度計の上に載る付加機能として扱う。

企画・設計の詳細と、なぜそう決めたかは `docs/PROJECT.md` にある。設計判断に迷ったら先に読むこと。

## 現状

- Swift ファイル 16 本はシミュレータ向けにビルドが通る（警告なし）。シミュレータでは起動確認済み、実機では未起動
- Xcode プロジェクトは `project.yml`（XcodeGen）から生成する
- 実機・実走での確認は未実施（GPS 平滑化、針の重さ）

## ビルド

```sh
brew install xcodegen          # 未導入なら
xcodegen generate
xcodebuild -project Speedometer.xcodeproj -scheme Speedometer \
  -destination 'generic/platform=iOS Simulator' build
```

ビルドだけなら generic でよい（SDK と同じ iOS のシミュレータが無くても通る）。シミュレータで起動するときは `xcrun simctl list devices available` で名前を確認して `platform=iOS Simulator,name=<名前>` を指定する。
ファイルを追加・削除したら `xcodegen generate` をやり直し、生成された `.xcodeproj` と `Speedometer/Info.plist` も一緒にコミットする（Xcode Cloud がそのままビルドするため）。手で編集せず、設定は `project.yml` に書く。

TestFlight は `main` を `staging/<バージョン>` に push して配信する（`testflight` スキル）。

## 技術スタック

- iOS 17+ / SwiftUI / SwiftData / CoreLocation / MapKit
- 外部パッケージなし
- 記録は端末の SwiftData だけに保存する。AT Protocol での公開は一旦削除した（復活の判断材料は PROJECT.md 5b 章）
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
  RunCurveView          ランカーブ（速度–距離曲線。自転車・鉄道のみ）
  SpeedRecord           SwiftData モデル
  SettingsView / Record*View   UI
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

### UI
- 走行中（2.5 m/s 以上）はシェア操作を無効にする。ただし電車・新幹線（`Vehicle.isPassenger`）は乗客なので走行中もシェアできる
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
5. N02 で `catalog/build_catalog.py` を実行し、`RecordDetailsEditor` を接続

未着手・要検証の一覧は `docs/PROJECT.md` 6章。

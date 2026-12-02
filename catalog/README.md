# 路線カタログの作り方

## 構成

| ファイル | 由来 | 更新頻度 |
|---|---|---|
| `lines.seed.json` | **手作業** | 乗る路線が増えたとき |
| `readings.json` | 手作業（任意） | 同上 |
| `build_catalog.py` | — | — |
| → `lines.json` | 生成物 | ビルド時 |
| → `stations.json` | 生成物 | 国土数値情報の更新時（年1回） |
| → `report.md` | 生成物 | 確認用 |

`lines.json` と `stations.json` をアプリの Bundle に入れて `RailwayCatalog.load()` で読みます。

## 手順

1. https://nlftp.mlit.go.jp/ksj/ から「鉄道データ（N02）」の最新年度を GeoJSON でダウンロード
2. `lines.seed.json` に乗る路線を追記
3. 実行

```
python3 build_catalog.py \
  --lines lines.seed.json \
  --n02 N02-24_Station.geojson \
  --out ../Resources
```

4. `report.md` を開き、駅数が 0 や異常に多い路線の `n02Sources` を直す
5. 「カタログ未収録の路線」から、乗る予定のあるものを `lines.seed.json` に足す

## 出典表記（必須）

国土数値情報を使うので、アプリ内のどこかに出典を明記してください。設定画面かアバウト画面が適切です。

```
駅データ出典: 国土数値情報（鉄道データ）国土交通省
```

## lines.seed.json のフィールド

```jsonc
{
  "id": "jre-takasaki",           // 一意。変更すると過去の記録との紐付けが切れる
  "name": "高崎線",                // 表示名。利用者が実際に使う呼称を書く
  "operatorName": "JR東日本",      // 表示用の略称でよい
  "reading": "たかさきせん",         // 検索用
  "aliases": ["上野東京ライン"],     // 検索でヒットさせたい別名
  "isHighSpeed": false,           // true なら速度計の既定を新幹線プロファイルに
  "trainNames": ["草津・四万"],     // 列車名の入力候補
  "rollingStocks": [],            // 車両形式。原則空。ユーザー入力の蓄積で埋まる

  // 以下はスクリプト用。アプリには出力されない
  "n02Sources": ["高崎線"],        // N02 の路線名。複数指定可
  "range": ["大宮", "黒磯"],        // N02 路線の一部だけを使う場合の区間
  "note": ""
}
```

### `n02Sources` の考え方

N02 の路線名は正式（登録）名称なので、利用者の呼称とずれます。ここでズレを吸収します。

- **宇都宮線** → N02 では「東北線」。`range: ["大宮", "黒磯"]` で都心区間を除外
- **湘南新宿ライン** → 物理路線がない運転系統名。関係する N02 路線を全部並べる
- **京急本線・京成本線・相鉄本線** → N02 ではどれも「本線」。`operatorName` で自動的に絞られる

### `range` の限界

始点終点を結ぶ**線分への射影**で切っているので、大きく湾曲する路線では取りこぼします。`report.md` の駅数が想定より少なければ、`range` をやめて `n02Sources` を細かく分ける方向で調整してください。

## 車両形式の扱い

**カタログには入れていません。** 車両は毎年入れ替わるうえ（E8系が2026年3月改正で全「つばさ」に統一されたように）、事業者ごとの形式を網羅的に維持するのは現実的でないためです。

代わりに、アプリ側で**ユーザーが入力した車両形式を路線ごとに蓄積し、候補リストにする**実装にしてください。最初は空欄からの手入力ですが、数回入力すれば自分の乗る路線については候補が揃います。

```swift
// 候補 = ユーザーの入力履歴（頻度順）+ カタログの seed（通常は空）
func rollingStockOptions(for lineName: String,
                         history: [SpeedRecord],
                         catalog: CatalogLine?) -> [String] {
    let used = history
        .filter { $0.lineName == lineName }
        .compactMap(\.rollingStock)
    let ranked = Dictionary(grouping: used, by: { $0 })
        .sorted { $0.value.count > $1.value.count }
        .map(\.key)
    let seed = catalog?.rollingStocks ?? []
    return ranked + seed.filter { !ranked.contains($0) }
}
```

`rollingStocks` フィールド自体は残してあるので、必要になったら特定の路線にだけ書き足せます。

## 列車名

車両形式と違い、列車名（のぞみ・つばさ・ラビューなど）は長期間変わらないのでカタログに入れています。30路線に設定済みです。こちらもユーザー入力の蓄積と併用してください。

## 読みがな

N02 に駅の読みがなは含まれません。必要なら `readings.json` を置いてください。

```json
{ "大宮": "おおみや", "上尾": "あげお", "蓮田": "はすだ" }
```

無くても漢字での検索は効くので、後回しで構いません。

## シードの範囲

現在 59 路線。新幹線全線と首都圏・埼玉が中心です。全国は 1000 本超あるので、`report.md` の未収録リストを見ながら必要な分だけ足していく運用を想定しています。

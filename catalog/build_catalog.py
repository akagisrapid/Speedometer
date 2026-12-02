#!/usr/bin/env python3
"""
国土数値情報（鉄道）N02 の駅データから、アプリにバンドルする stations.json を作る。

入力:
  - lines.seed.json     手作業で作った路線カタログ
  - N02-*_Station.geojson  国土数値情報からダウンロードした駅データ

出力:
  - stations.json       アプリにバンドルする駅データ
  - lines.json          id の整合を取った路線カタログ（seed から不要フィールドを落としたもの）
  - report.md           マッチ状況と、カタログに未収録の路線一覧

使い方:
  python build_catalog.py \
      --lines lines.seed.json \
      --n02 N02-24_Station.geojson \
      --out ./output

国土数値情報は https://nlftp.mlit.go.jp/ksj/ からダウンロードする。
出典表記が必要なので、アプリ内に「出典: 国土数値情報（鉄道データ）国土交通省」を必ず表示すること。
"""

from __future__ import annotations

import argparse
import json
import re
import unicodedata
from collections import defaultdict
from pathlib import Path


# --------------------------------------------------------------------------
# 正規化
# --------------------------------------------------------------------------

def normalize(s: str) -> str:
    """全角半角・記号ゆれを吸収して比較用の文字列にする"""
    if not s:
        return ""
    s = unicodedata.normalize("NFKC", s)
    s = s.replace("ヶ", "ケ").replace("ヵ", "カ")
    s = re.sub(r"[\s　・（）()]", "", s)
    return s


def strip_station_suffix(name: str) -> str:
    """N02 の駅名は「大宮」「大宮駅」が混在しうるので末尾の「駅」を落とす"""
    n = name.strip()
    return n[:-1] if n.endswith("駅") else n


# --------------------------------------------------------------------------
# N02 の読み込み
# --------------------------------------------------------------------------

# N02 の属性名（製品仕様書 3.x）
#   N02_001 鉄道区分  N02_002 事業者種別
#   N02_003 路線名    N02_004 運営会社
#   N02_005 駅名
ATTR_LINE = "N02_003"
ATTR_OPERATOR = "N02_004"
ATTR_STATION = "N02_005"
ATTR_CATEGORY = "N02_001"


def load_n02_stations(path: Path) -> list[dict]:
    """駅の GeoJSON を読み、(駅名, 路線名, 運営会社, 代表座標) のリストにする。

    N02 の駅は LineString（ホームの範囲）なので、中心点を代表座標とする。
    同じ駅が路線ごとに複数レコードに分かれているため、
    (駅名, 路線名, 運営会社) で一意化する。
    """
    with path.open(encoding="utf-8") as f:
        data = json.load(f)

    seen: dict[tuple, dict] = {}

    for feature in data.get("features", []):
        props = feature.get("properties", {})
        geom = feature.get("geometry") or {}

        station_name = strip_station_suffix(props.get(ATTR_STATION, "") or "")
        line_name = (props.get(ATTR_LINE, "") or "").strip()
        operator = (props.get(ATTR_OPERATOR, "") or "").strip()
        category = (props.get(ATTR_CATEGORY, "") or "").strip()

        if not station_name or not line_name:
            continue

        coords = extract_coordinates(geom)
        if not coords:
            continue

        lon = sum(c[0] for c in coords) / len(coords)
        lat = sum(c[1] for c in coords) / len(coords)

        key = (normalize(station_name), normalize(line_name), normalize(operator))
        if key in seen:
            continue

        seen[key] = {
            "station": station_name,
            "line": line_name,
            "operator": operator,
            "category": category,
            "lat": round(lat, 6),
            "lon": round(lon, 6),
        }

    return list(seen.values())


def extract_coordinates(geom: dict) -> list[list[float]]:
    t = geom.get("type")
    c = geom.get("coordinates")
    if not c:
        return []
    if t == "Point":
        return [c]
    if t == "LineString":
        return c
    if t == "MultiLineString":
        return [p for part in c for p in part]
    if t == "Polygon":
        return c[0] if c else []
    return []


# --------------------------------------------------------------------------
# 突き合わせ
# --------------------------------------------------------------------------

def build(lines_path: Path, n02_path: Path, out_dir: Path) -> None:
    catalog = json.loads(lines_path.read_text(encoding="utf-8"))
    n02 = load_n02_stations(n02_path)

    # 路線名（正規化）→ N02 レコード
    by_line: dict[str, list[dict]] = defaultdict(list)
    for rec in n02:
        by_line[normalize(rec["line"])].append(rec)

    # 駅名 → {id, name, reading, lat, lon, lineIDs}
    stations: dict[str, dict] = {}
    matched_lines: set[str] = set()
    report_rows: list[tuple[str, int, str]] = []

    for line in catalog:
        line_id = line["id"]
        sources = line.get("n02Sources", [])
        operator_hint = normalize(line.get("operatorName", ""))

        candidates: list[dict] = []
        for source in sources:
            key = normalize(source)
            hits = by_line.get(key, [])
            if not hits:
                continue
            matched_lines.add(key)

            # 同名路線が複数事業者にある（「本線」「新宿線」など）ので
            # 運営会社でさらに絞る
            if len(sources) == 1 and operator_hint:
                filtered = [
                    h for h in hits
                    if operator_hint and _operator_matches(operator_hint, h["operator"])
                ]
                hits = filtered or hits

            candidates.extend(hits)

        # range が指定されていれば、その区間の駅だけに絞る
        rng = line.get("range")
        if rng and len(rng) == 2:
            candidates = slice_by_range(candidates, rng[0], rng[1])

        if not candidates:
            report_rows.append((line["name"], 0, "N02 に該当なし → n02Sources を確認"))
            continue

        for rec in candidates:
            entry = find_or_create_station(stations, rec)
            if line_id not in entry["lineIDs"]:
                entry["lineIDs"].append(line_id)

        report_rows.append((line["name"], len(candidates), "OK"))

    # カタログ未収録の N02 路線
    uncovered = sorted(
        {
            (rec["operator"], rec["line"])
            for rec in n02
            if normalize(rec["line"]) not in matched_lines
        },
        key=lambda x: (x[0], x[1]),
    )

    # 出力
    out_dir.mkdir(parents=True, exist_ok=True)

    # lines.json はアプリが読む形に絞る（n02Sources / range / note は落とす）
    app_lines = [
        {
            "id": l["id"],
            "name": l["name"],
            "operatorName": l["operatorName"],
            "reading": l["reading"],
            "aliases": l.get("aliases", []),
            "isHighSpeed": l.get("isHighSpeed", False),
            "trainNames": l.get("trainNames", []),
            "rollingStocks": l.get("rollingStocks", []),
        }
        for l in catalog
    ]

    # 読みがなの補完（任意）。readings.json があれば駅名 → よみ を埋める
    readings = load_readings(lines_path.parent / "readings.json")
    station_list = []
    for entry in sorted(stations.values(), key=lambda s: s["id"]):
        entry.pop("_count", None)
        if not entry["reading"]:
            entry["reading"] = readings.get(normalize(entry["name"]), "")
        station_list.append(entry)

    write_json(out_dir / "lines.json", app_lines)
    write_json(out_dir / "stations.json", station_list)
    write_report(out_dir / "report.md", report_rows, uncovered, len(stations))

    print(f"路線 {len(app_lines)} 件 / 駅 {len(stations)} 件を書き出しました")
    print(f"未収録の N02 路線: {len(uncovered)} 件 → report.md を参照")


# 同名駅をひとつにまとめる距離のしきい値 [m]
# 新幹線ホームと在来線ホームは離れているので広めに取る（大宮・新横浜など）。
# 一方、同名の別駅（例: 全国に複数ある「本町」）を潰さない程度に抑える。
STATION_MERGE_RADIUS_M = 1200


def find_or_create_station(stations: dict, rec: dict) -> dict:
    """同名かつ近接する駅がすでにあればそれを返し、なければ作る。

    N02 は「駅×路線」で1レコードなので、そのまま入れると
    大宮が新幹線用と在来線用に分裂してしまう。
    """
    key_name = normalize(rec["station"])

    for entry in stations.values():
        if normalize(entry["name"]) != key_name:
            continue
        if haversine_m(entry["latitude"], entry["longitude"],
                       rec["lat"], rec["lon"]) <= STATION_MERGE_RADIUS_M:
            # 代表座標は取り込んだレコードの平均に寄せる
            n = entry.setdefault("_count", 1)
            entry["latitude"] = round((entry["latitude"] * n + rec["lat"]) / (n + 1), 6)
            entry["longitude"] = round((entry["longitude"] * n + rec["lon"]) / (n + 1), 6)
            entry["_count"] = n + 1
            return entry

    sid = f"st-{key_name}-{rec['lat']:.2f}-{rec['lon']:.2f}"
    entry = {
        "id": sid,
        "name": rec["station"],
        "reading": "",   # N02 に読みがなはない。readings.json があれば後段で補完する
        "latitude": rec["lat"],
        "longitude": rec["lon"],
        "lineIDs": [],
        "_count": 1,
    }
    stations[sid] = entry
    return entry


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    from math import radians, sin, cos, asin, sqrt
    r = 6_371_000
    dlat = radians(lat2 - lat1)
    dlon = radians(lon2 - lon1)
    a = sin(dlat / 2) ** 2 + cos(radians(lat1)) * cos(radians(lat2)) * sin(dlon / 2) ** 2
    return 2 * r * asin(sqrt(a))


def _operator_matches(hint: str, operator: str) -> bool:
    """「JR東日本」と「東日本旅客鉄道」のような表記ゆれを吸収する"""
    op = normalize(operator)
    table = {
        "jr東日本": "東日本旅客鉄道",
        "jr東海": "東海旅客鉄道",
        "jr西日本": "西日本旅客鉄道",
        "jr九州": "九州旅客鉄道",
        "jr北海道": "北海道旅客鉄道",
        "jr四国": "四国旅客鉄道",
        "都営地下鉄": "東京都",
    }
    canonical = table.get(hint.lower(), hint)
    return normalize(canonical) in op or op in normalize(canonical)


def slice_by_range(records: list[dict], start: str, end: str) -> list[dict]:
    """指定した2駅を結ぶ直線上に近い駅だけを残す粗い区間切り出し。

    N02 に駅の並び順情報はないので、始点終点を結ぶ線分への射影位置 0..1 で判定する。
    路線が大きく湾曲していると取りこぼすため、結果は report で確認すること。
    """
    def find(name: str) -> dict | None:
        target = normalize(strip_station_suffix(name))
        for r in records:
            if normalize(r["station"]) == target:
                return r
        return None

    a, b = find(start), find(end)
    if not a or not b:
        return records

    ax, ay = a["lon"], a["lat"]
    bx, by = b["lon"], b["lat"]
    dx, dy = bx - ax, by - ay
    length_sq = dx * dx + dy * dy
    if length_sq == 0:
        return records

    result = []
    for r in records:
        px, py = r["lon"] - ax, r["lat"] - ay
        t = (px * dx + py * dy) / length_sq
        # 端に少し余裕を持たせる
        if -0.05 <= t <= 1.05:
            result.append(r)
    return result


# --------------------------------------------------------------------------
# 出力
# --------------------------------------------------------------------------

def load_readings(path: Path) -> dict[str, str]:
    """駅名 → よみがな の対応表。N02 には読みがなが含まれないため任意で用意する。
    形式: {"大宮": "おおみや", "上尾": "あげお"}
    """
    if not path.exists():
        return {}
    raw = json.loads(path.read_text(encoding="utf-8"))
    return {normalize(k): v for k, v in raw.items()}


def write_json(path: Path, obj) -> None:
    path.write_text(
        json.dumps(obj, ensure_ascii=False, indent=1, sort_keys=False),
        encoding="utf-8",
    )


def write_report(path: Path,
                 rows: list[tuple[str, int, str]],
                 uncovered: list[tuple[str, str]],
                 station_count: int) -> None:
    lines = [
        "# カタログ生成レポート",
        "",
        f"駅 {station_count} 件を出力しました。",
        "",
        "## 路線ごとのマッチ状況",
        "",
        "| 路線 | 駅数 | 状態 |",
        "|---|---:|---|",
    ]
    for name, count, status in rows:
        flag = "" if status == "OK" else "**"
        lines.append(f"| {name} | {count} | {flag}{status}{flag} |")

    lines += [
        "",
        "駅数が極端に多い／少ない路線は `n02Sources` か `range` の指定を見直してください。",
        "",
        "## カタログ未収録の路線",
        "",
        "以下は N02 に存在するがカタログにない路線です。使う路線から順に足していってください。",
        "",
        "| 運営会社 | 路線名 |",
        "|---|---|",
    ]
    for operator, line in uncovered:
        lines.append(f"| {operator} | {line} |")

    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


# --------------------------------------------------------------------------

def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--lines", type=Path, required=True)
    parser.add_argument("--n02", type=Path, required=True)
    parser.add_argument("--out", type=Path, default=Path("./output"))
    args = parser.parse_args()

    build(args.lines, args.n02, args.out)


if __name__ == "__main__":
    main()

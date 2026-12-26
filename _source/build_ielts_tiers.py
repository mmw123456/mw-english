"""将 1,304 词精确分层 CSV 转换为 App 内置只读资产 app/assets/data/ielts_tiers.json。

来源：C:\\Users\\34604\\.gemini\\antigravity\\scratch\\ielts-vocab-tiering\\00-总表-1304词完整分层.csv
产出：app/assets/data/ielts_tiers.json

字段约定（紧凑键名减小包体，Dart 侧由 IeltsTierBank 解码）：
- w: 小写归一化 word_key
- dw: 展示词形
- t: 分层（"1A" / "1B" / "2" / "3"）
- b: 批次简码（"top300" / "core301" / "solid601" / "advanced" / "attached" / "archive"）
- o: 层内顺位（int）
- src: 来源（"820" / "484"）
- h: 挂靠主词（Tier 2 非空，小写）
- f: 附带同族词（逗号拆分去空）
- c: 易混提醒（去除「易混:」前缀后的提示）
- ph: 音标
- m: 完整释义（供新增 484 词中不在 dict.sqlite 的 14 个词离线兜底）
"""

import csv
import json
import os
from collections import Counter

SRC_CSV = r"C:\Users\34604\.gemini\antigravity\scratch\ielts-vocab-tiering\00-总表-1304词完整分层.csv"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_JSON = os.path.join(ROOT, "app", "assets", "data", "ielts_tiers.json")

TIER_MAP = {
    "Tier 1A": "1A",
    "Tier 1B": "1B",
    "Tier 2": "2",
    "Tier 3": "3",
}

BATCH_MAP = {
    "第1批-超高频Top300": "top300",
    "第2批-核心301-600": "core301",
    "第3批-稳固601+": "solid601",
    "第4批-进阶拓展": "advanced",
    "挂靠主卡（不占配额）": "attached",
    "冷存档（真题撞≥2次再启用）": "archive",
}


def main():
    with open(SRC_CSV, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))

    items = []
    seen = set()
    for r in rows:
        dw = r["单词"].strip()
        w = " ".join(dw.lower().split())
        if not w or w in seen:
            continue
        seen.add(w)

        tier = TIER_MAP[r["分层"].strip()]
        batch = BATCH_MAP[r["推荐批次"].strip()]
        ord_raw = r["层内顺位"].strip()
        order = int(ord_raw) if ord_raw.isdigit() else 0
        src = "820" if r["来源"].strip() == "旧820" else "484"
        head = " ".join(r["挂靠主词"].strip().lower().split())
        fam_raw = r["附带同族词"].strip()
        fam = [x.strip() for x in fam_raw.replace("，", ",").replace(";", ",").split(",") if x.strip()]
        conf = r["易混提醒"].strip()
        if conf.startswith("易混:") or conf.startswith("易混："):
            conf = conf[3:].strip()
        ph = r["音标"].strip()
        meaning = r["完整释义"].strip()

        entry = {
            "w": w,
            "t": tier,
            "b": batch,
            "o": order,
            "src": src,
            "ph": ph,
            "m": meaning,
        }
        if dw != w:
            entry["dw"] = dw
        if head:
            entry["h"] = head
        if fam:
            entry["f"] = fam
        if conf:
            entry["c"] = conf
        items.append(entry)

    # 排序：Tier 1A -> 1B -> 2 -> 3，层内按顺位升序，最后按词形稳定排
    tier_rank = {"1A": 0, "1B": 1, "2": 2, "3": 3}
    items.sort(key=lambda x: (tier_rank[x["t"]], x["o"], x["w"]))

    os.makedirs(os.path.dirname(OUT_JSON), exist_ok=True)
    with open(OUT_JSON, "w", encoding="utf-8", newline="\n") as f:
        json.dump(items, f, ensure_ascii=False, separators=(",", ":"))

    size = os.path.getsize(OUT_JSON)
    print(f"WROTE {OUT_JSON}: {len(items)} items, {size} bytes ({size/1024:.1f} KB)")
    print("TIERS:", Counter(x["t"] for x in items))
    print("SOURCES:", Counter(x["src"] for x in items))
    orphans = [x["w"] for x in items if x["t"] == "2" and x.get("h") not in seen]
    print("ORPHANS:", len(orphans))
    assert len(items) == 1304, f"Expected 1304, got {len(items)}"
    assert len(orphans) == 0, f"Orphans found: {orphans}"


if __name__ == "__main__":
    main()

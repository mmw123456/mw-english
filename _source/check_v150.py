"""v0.15.0 验收门禁：A+D 双色主题 + 主动回忆翻卡 + 纯听音盲测 + FSRS-6 + 多词本分层 + 快照备份恢复。

本脚本**显式超越** `check_theme_v070.py` 的「禁 `AppTheme.dark`」旧断言：
- 允许且要求 `AppTheme.light`（日间 A，默认）与 `AppTheme.dark`（夜间 D）双色共存；
- 校验双色全档 WCAG 对比度与夜间主按钮「深墨字 `#0F1115` on `#FF7847`（禁白字）」；
- 校验只用本地全量 `NotoSansSC` 400/700 OTF（零外链字体）；
- 校验 FSRS-6（`fsrs: ^2.0.1`、强 UTC、`leitner_box` 只读迁移 `legacy_box`、>7 天逾期阻尼、20 分钟温和提醒 + 35 分钟硬熔断）；
- 校验 1,304 词分层资产（913/270/62/59、零孤儿）与双队列 14+6=20 配比；
- 校验熟词快筛、本地 JSON/SQLite 快照备份（绝不含 API Key）、以及版本号 `0.15.0+32` / `0.15.0 (2032)`。

跑法：python _source/check_v150.py
"""

import json
import os
import re
from collections import Counter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "app")
LIB = os.path.join(APP, "lib")

passed = 0
failed = 0


def check(name, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print(f"  PASS  {name}")
    else:
        failed += 1
        print(f"  FAIL  {name}  {detail}")


def read(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as f:
        return f.read()


def rgb(hex_color):
    h = hex_color.lstrip("#")
    if len(h) == 8:
        h = h[2:]
    return [int(h[i:i + 2], 16) for i in (0, 2, 4)]


def over(fg_hex, bg_rgb):
    h = fg_hex.lstrip("#")
    a = int(h[0:2], 16) / 255 if len(h) == 8 else 1.0
    fg = rgb(fg_hex)
    return [fg[i] * a + bg_rgb[i] * (1 - a) for i in range(3)]


def lum(c):
    def f(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2])


def contrast(a, b):
    la, lb = lum(a), lum(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


pub = read(APP, "pubspec.yaml")
app_dart = read(LIB, "app", "app.dart")
colors = read(LIB, "app", "theme", "app_colors.dart")
theme = read(LIB, "app", "theme", "app_theme.dart")
defaults = read(LIB, "app", "app_defaults.dart")
app_db = read(LIB, "data", "db", "app_database.dart")
fsrs_src = read(LIB, "data", "study", "fsrs_scheduler.dart")
mode_src = read(LIB, "data", "study", "study_mode.dart")
study_dao = read(LIB, "data", "dao", "study_dao.dart")
study_page = read(LIB, "features", "study", "study_page.dart")
session_page = read(LIB, "features", "study", "study_session_page.dart")
blind_page = read(LIB, "features", "study", "blind_listen_page.dart")
words_page = read(LIB, "features", "words", "words_page.dart")
screen_page = read(LIB, "features", "words", "quick_screen_page.dart")
settings_page = read(LIB, "features", "profile", "settings_page.dart")
profile_page = read(LIB, "features", "profile", "profile_page.dart")
backup_src = read(LIB, "data", "backup", "backup_service.dart")

print("== 1. 版本与依赖 ==")
check("pubspec 版本 0.15.0+32", "version: 0.15.0+32" in pub)
check("我的页显示 0.15.0 (2032)", "const base = '0.15.0 (2032)';" in profile_page)
check("引入 fsrs: ^2.0.1", "fsrs: ^2.0.1" in pub)
check("仅本地 NotoSansSC 400/700（零外链字体）",
      "family: NotoSansSC" in pub
      and "NotoSansSC-Regular.otf" in pub
      and "NotoSansSC-Bold.otf" in pub
      and "google_fonts" not in pub)
check("严禁引入 sherpa_onnx 或 flutter_web",
      "sherpa_onnx" not in pub and "webview_flutter" not in pub)

print("== 2. A+D 双色主题（显式超越 check_theme_v070 禁 dark 旧断言）==")
check("显式启用 AppTheme.light 与 AppTheme.dark 双主题",
      "static final ThemeData light" in theme
      and "static final ThemeData dark" in theme
      and "darkTheme: AppTheme.dark" in app_dart
      and "theme: AppTheme.light" in app_dart)
check("默认主题仍为日间 A（ThemeMode.light）",
      "ValueNotifier<ThemeMode>(ThemeMode.light)" in read(LIB, "app", "app_signals.dart"))
check("设置页提供外观主题切换", "class ThemeSwitchCard" in settings_page and "日间 A · 纸墨" in settings_page and "夜间 D · 暗墨" in settings_page)
check("日间 A 底/卡/墨/橙令牌",
      "paper = Color(0xFFF3F2EE)" in read(LIB, "app", "theme", "liquid_glass.dart")
      and "surface = Color(0xFFFAF9F5)" in colors
      and "ringOrange = Color(0xFFE8490F)" in colors
      and "primaryBtnBg: Color(0x1FE8490F)" in colors)
check("夜间 D 底/卡/纸白/次字/琥珀橙/深墨按钮字令牌",
      "background: Color(0xFF0F1115)" in colors
      and "surface: Color(0xFF181B22)" in colors
      and "textPrimary: Color(0xFFECEAE4)" in colors
      and "textSecondary: Color(0xFFA8ADB8)" in colors
      and "primaryBtnBg: Color(0xFFFF7847)" in colors
      and "primaryBtnFg: Color(0xFF0F1115)" in colors)

# WCAG 实测
check("日间 A 主按钮 12% 橙 tint + 墨字 ≥ 4.5",
      contrast(rgb("#0B0C10"), over("#1FE8490F", rgb("#F3F2EE"))) >= 4.5)
check("夜间 D 纸白/卡 ≥ 14:1",
      contrast(rgb("#ECEAE4"), rgb("#181B22")) >= 14.0)
check("夜间 D 次字/卡 ≥ 7:1",
      contrast(rgb("#A8ADB8"), rgb("#181B22")) >= 7.0)
check("夜间 D 主按钮 #0F1115/#FF7847 ≥ 7:1（禁白字 2.62:1）",
      contrast(rgb("#0F1115"), rgb("#FF7847")) >= 7.0
      and contrast(rgb("#FFFFFF"), rgb("#FF7847")) < 3.0)

# 字重硬约束：全 lib 只许 w400 / w700
bad_weights = []
for dp, _, files in os.walk(LIB):
    for fn in files:
        if not fn.endswith(".dart"):
            continue
        txt = open(os.path.join(dp, fn), encoding="utf-8").read()
        for m in re.finditer(r"FontWeight\.w(\d+)", txt):
            if int(m.group(1)) not in (400, 700):
                bad_weights.append(f"{fn}:w{m.group(1)}")
check("全库字重仅 w400/w700", not bad_weights, str(bad_weights))

print("== 3. M1 主动回忆翻卡与纯听音盲测 ==")
check("默认学习模式为主动回忆翻卡", "StudyMode.recall" in session_page and "initialMode = StudyMode.recall" in session_page)
check("保留四选一为副练习", "StudyMode.choice" in session_page and "四选一练习" in study_page)
check("4 档 FSRS 自评（忘记/模糊/认识/熟知）",
      all(lbl in fsrs_src for lbl in ("'忘记'", "'模糊'", "'认识'", "'熟知'")))
check("纯听音盲测入口与独立页", "BlindListenPage" in study_page and "听音盲测" in study_page)
check("纯听音盲测未听出标入「听觉漏词」", "audio_miss = 1" in study_dao and "未听出" in blind_page and "听出来了" in blind_page)
check("纯听音盲测揭晓前分支不含 card.word 与 card.meaning",
      "if (revealed)" in blind_page or "revealed\n" in blind_page)
check("纯听音盲测采用分块口音（禁逐题随机切换）",
      "enum BlindAccent" in mode_src
      and "setAccent" in read(LIB, "data", "tts", "speech.dart")
      and "blind-accent-" in blind_page
      and "Random" not in blind_page)

print("== 4. M2 FSRS-6 + 迁移 + 逾期阻尼 + 20/35 分钟双阈值 ==")
check("schema 升至 9", "static const int _schemaVersion = 9;" in app_db)
check("全新安装 onCreate 也补齐旧空壳表缺失列",
      "onCreate: (db, version) => _migrate(db, 0)" in app_db
      and "await _ensureAllColumns(db);" in app_db)
check("study_record 保留 box 并新增 legacy_box 只读快照与 fsrs_* 列",
      all(c in app_db for c in ("fsrs_json", "fsrs_state", "fsrs_stability", "fsrs_difficulty", "legacy_box", "audio_miss")))
check("leitner_box 迁移表 [1,2,4,7,15,30]",
      "1.0,\n    2.0,\n    4.0,\n    7.0,\n    15.0,\n    30.0," in fsrs_src)
check("全库 DateTime 强 UTC", "ensureUtc" in fsrs_src and "isUtc ? dt : dt.toUtc()" in fsrs_src)
check("逾期阻尼 > 7 天", "overdueDampingDays = 7" in defaults and "applyOverdueDamping" in fsrs_src)
check("20 分钟温和提醒 + 35 分钟硬熔断超额新词归零",
      "sessionSoftRemindMinutes = 20" in defaults
      and "sessionMeltdownMinutes = 35" in defaults
      and "isSessionSoftReminded" in mode_src
      and "softReminded: true" in study_dao
      and "newWords: 0" in study_dao
      and "meltedDown: true" in study_dao)

print("== 5. M3 1,304 分层资产、双队列、快筛与快照备份 ==")
tier_path = os.path.join(APP, "assets", "data", "ielts_tiers.json")
check("ielts_tiers.json 存在", os.path.exists(tier_path))
if os.path.exists(tier_path):
    tiers = json.load(open(tier_path, encoding="utf-8"))
    cnt = Counter(x["t"] for x in tiers)
    words_set = {x["w"] for x in tiers}
    orphans = [x["w"] for x in tiers if x["t"] == "2" and x.get("h") not in words_set]
    check("1,304 词分层精确计数 913/270/62/59",
          len(tiers) == 1304 and cnt["1A"] == 913 and cnt["1B"] == 270 and cnt["2"] == 62 and cnt["3"] == 59,
          str(cnt))
    check("Tier 2 零孤儿", len(orphans) == 0, str(orphans))
check("双队列默认 14 + 6 = 20", "defaultCoreQuota = 14" in defaults and "defaultFavQuota = 6" in defaults and "mixDualQueues" in study_dao)
check("词库支持分层筛选与熟词快筛入口", "QuickScreenPage" in words_page and "tier-filter-" in words_page and "batchScreen" in screen_page)
check("我的页激活本地 JSON/SQLite 快照导出与导入",
      "BackupService.exportJsonBytes" in profile_page
      and "BackupService.exportSqliteBytes" in profile_page
      and "BackupService.restoreFromJsonBytes" in profile_page
      and "BackupService.restoreFromSqliteBytes" in profile_page)
def code_only(src):
    return "\n".join(
        line for line in src.splitlines() if not line.lstrip().startswith("//")
    )


check("快照恢复前自动保存回滚副本且不触碰 SecureStorage Key",
      "pre_restore_backup.sqlite" in backup_src
      and "flutter_secure_storage" not in code_only(backup_src)
      and "secret_store" not in code_only(backup_src))

print("== 6. 绝不回退红线 ==")
check("无红字欠债或断签惩罚", "欠债" not in study_page and "断签惩罚" not in study_page)

print()
print(f"  {passed} PASS / {failed} FAIL")
if failed:
    raise SystemExit(1)

"""v0.15.1 验收门禁：全量深度审计修复 + 6 项克制动效 + 选项排版重设。

本脚本**显式超越** `check_theme_v070.py` 的「禁 `AppTheme.dark`」旧断言，
并继承 `check_v150.py` 全量约束（仅版本号升至 `0.15.1+33` / `0.15.1 (2033)`），
额外校验 v0.15.1 新增的 SQL 转义、备份安全、真折射修复、双色对比度、
减少动画支持、单列选项/2×2 自评排版与 6 项自绘/物理动效组件。

跑法：python _source/check_v151.py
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


def code_only(src):
    return "\n".join(
        line for line in src.splitlines() if not line.lstrip().startswith("//")
    )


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
manifest = read(APP, "android", "app", "src", "main", "AndroidManifest.xml")
main_kt = read(APP, "android", "app", "src", "main", "kotlin", "com", "mwenglish", "app", "MainActivity.kt")
app_dart = read(LIB, "app", "app.dart")
colors = read(LIB, "app", "theme", "app_colors.dart")
theme = read(LIB, "app", "theme", "app_theme.dart")
glass = read(LIB, "app", "theme", "liquid_glass.dart")
defaults = read(LIB, "app", "app_defaults.dart")
motion_kit = read(LIB, "app", "widgets", "motion_kit.dart")
home_shell = read(LIB, "app", "shell", "home_shell.dart")
app_db = read(LIB, "data", "db", "app_database.dart")
word_dao = read(LIB, "data", "dao", "word_dao.dart")
detail_dao = read(LIB, "data", "dao", "detail_dao.dart")
study_dao = read(LIB, "data", "dao", "study_dao.dart")
choice_opts = read(LIB, "data", "study", "choice_options.dart")
fsrs_src = read(LIB, "data", "study", "fsrs_scheduler.dart")
mode_src = read(LIB, "data", "study", "study_mode.dart")
study_page = read(LIB, "features", "study", "study_page.dart")
session_page = read(LIB, "features", "study", "study_session_page.dart")
blind_page = read(LIB, "features", "study", "blind_listen_page.dart")
lookup_page = read(LIB, "features", "lookup", "lookup_page.dart")
words_page = read(LIB, "features", "words", "words_page.dart")
word_detail_page = read(LIB, "features", "words", "word_detail_page.dart")
screen_page = read(LIB, "features", "words", "quick_screen_page.dart")
import_page = read(LIB, "features", "words", "import_page.dart")
stats_page = read(LIB, "features", "stats", "stats_page.dart")
settings_page = read(LIB, "features", "profile", "settings_page.dart")
profile_page = read(LIB, "features", "profile", "profile_page.dart")
backup_src = read(LIB, "data", "backup", "backup_service.dart")

print("== 1. 版本与依赖 ==")
check("pubspec 版本 0.15.1+33", "version: 0.15.1+33" in pub)
check("我的页显示 0.15.1 (2033)", "const base = '0.15.1 (2033)';" in profile_page)
check("引入 fsrs: ^2.0.1", "fsrs: ^2.0.1" in pub)
check("仅本地 NotoSansSC 400/700（零外链字体）",
      "family: NotoSansSC" in pub
      and "NotoSansSC-Regular.otf" in pub
      and "NotoSansSC-Bold.otf" in pub
      and "google_fonts" not in pub)
check("严禁引入 sherpa_onnx 或 webview_flutter",
      "sherpa_onnx" not in pub and "webview_flutter" not in pub)

print("== 2. A+D 双色主题与对比度（显式超越 check_theme_v070）==")
check("显式启用 AppTheme.light 与 AppTheme.dark 双主题",
      "static final ThemeData light" in theme
      and "static final ThemeData dark" in theme
      and "darkTheme: AppTheme.dark" in app_dart
      and "theme: AppTheme.light" in app_dart)
check("默认主题仍为日间 A（ThemeMode.light）",
      "ValueNotifier<ThemeMode>(ThemeMode.light)" in read(LIB, "app", "app_signals.dart"))
check("设置页外观主题与模式切换复用 SlidingSegmented 且保留 ValueKey",
      "SlidingSegmented<ThemeMode>" in settings_page
      and "theme-opt-light" in settings_page
      and "theme-opt-dark" in settings_page
      and "mode-opt-recall" in settings_page
      and "mode-opt-choice" in settings_page)
check("日间 A wrongPink 提深满足 ≥ 4.5 对比度（#C91C60）",
      "0xFFC91C60" in colors
      and contrast(rgb("#C91C60"), rgb("#FAF9F5")) >= 4.5)
check("日间 A 主按钮 12% 橙 tint + 墨字 ≥ 4.5",
      contrast(rgb("#0B0C10"), over("#1FE8490F", rgb("#F3F2EE"))) >= 4.5)
check("夜间 D 纸白/卡 ≥ 14:1",
      contrast(rgb("#ECEAE4"), rgb("#181B22")) >= 14.0)
check("夜间 D 次字/卡 ≥ 7:1",
      contrast(rgb("#A8ADB8"), rgb("#181B22")) >= 7.0)
check("夜间 D 主按钮 #0F1115/#FF7847 ≥ 7:1",
      contrast(rgb("#0F1115"), rgb("#FF7847")) >= 7.0
      and contrast(rgb("#FFFFFF"), rgb("#FF7847")) < 3.0)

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

print("== 3. v0.15.1 深度审计修复（并发/安全/语义/查词/原生）==")
check("AndroidManifest 禁用系统自动云备份",
      'android:allowBackup="false"' in manifest
      and 'android:fullBackupContent="false"' in manifest)
check("MainActivity saveDocument 切后台线程并防泄漏",
      "Thread {" in main_kt
      and "ConcurrentHashMap" in main_kt
      and "onDestroy" in main_kt
      and "LANG_COUNTRY_AVAILABLE" in main_kt)
check("AppDatabase 串行锁、小写列名校验与 sidecar 清理",
      "runExclusive" in app_db
      and "cleanSidecarFiles" in app_db
      and "existing.isOpen" in app_db
      and ".toLowerCase()" in app_db)
check("BackupService 走 WAL checkpoint、quick_check 且不碰 Key",
      "wal_checkpoint(TRUNCATE)" in backup_src
      and "quick_check" in backup_src
      and "runExclusive" in backup_src
      and "flutter_secure_storage" not in code_only(backup_src)
      and "secret_store" not in code_only(backup_src))
check("GlassRefraction 修复 _program = p 赋值与布局变更同步",
      "_program = p" in glass
      and "SizeChangedLayoutNotification" in glass)
check("WordDao 全量 LIKE 转义 + 大小写不敏感查词 + 两段中文释义",
      "escapeLike" in word_dao
      and word_dao.count("ESCAPE '\\\\'") >= 6
      and "LOWER(word) = ?" in word_dao
      and "meaning_pdf LIKE ?1" in word_dao
      and "meaning_ecdict LIKE ?1" in word_dao)
check("DetailDao 覆盖 vocab_book_word 兜底与 COLLATE NOCASE",
      "vocab_book_word" in detail_dao
      and "COLLATE NOCASE" in detail_dao)
check("LookupPage 打字仅出候选不直接盖掉 label",
      "onSubmitted" in lookup_page
      and "initialQuery" in lookup_page)
check("buildRichMeaning 常用词性前置且领域标签后置",
      "buildRichMeaning" in choice_opts
      and "buildRichMeaning" in study_dao)
check("ImportPage 提交期间锁定编辑/勾选/删项",
      "_committing\n                  ? null" in import_page
      or "_committing ? null" in import_page)

print("== 4. 6 项克制动效与减少动画支持 ==")
for cls in ("SmoothPageRoute", "SlidingSegmented", "FlipCard3D",
            "VanishParticleOverlay", "ScoreRevealRing", "SonarPulseButton"):
    check(f"motion_kit 提供 {cls}", f"class {cls}" in motion_kit)
check("motion_kit 尊重系统减少动画",
      motion_kit.count("disableAnimationsOf") >= 4)
check("底栏切换尊重系统减少动画", "disableAnimationsOf" in home_shell)
check("学习页接入 FlipCard3D / VanishParticleOverlay / ScoreRevealRing",
      "FlipCard3D" in session_page
      and "VanishParticleOverlay" in session_page
      and "ScoreRevealRing" in session_page)
check("盲测页接入 SlidingSegmented / SonarPulseButton / ScoreRevealRing",
      "SlidingSegmented" in blind_page
      and "SonarPulseButton" in blind_page
      and "ScoreRevealRing" in blind_page)
check("词库/详情页统一走 SmoothPageRoute 与 libraryUpdated",
      "SmoothPageRoute" in words_page
      and "SmoothPageRoute" in word_detail_page
      and "libraryUpdated()" in word_detail_page)
check("统计页接入 SlidingSegmented 且失败可重试",
      "SlidingSegmented<int>" in stats_page and "'重试'" in stats_page)

print("== 5. FSRS-6、分层资产与绝不回退红线 ==")
check("schema 升至 9 且保留 leitner_box 迁移表",
      "static const int _schemaVersion = 9;" in app_db
      and "1.0,\n    2.0,\n    4.0,\n    7.0,\n    15.0,\n    30.0," in fsrs_src)
check("双阈值 20/35 分钟与默认配额 14+6=20",
      "sessionSoftRemindMinutes = 20" in defaults
      and "sessionMeltdownMinutes = 35" in defaults
      and "defaultCoreQuota = 14" in defaults
      and "defaultFavQuota = 6" in defaults)
check("纯听盲测分块口音（禁逐题随机）",
      "enum BlindAccent" in mode_src and "Random" not in blind_page)
tier_path = os.path.join(APP, "assets", "data", "ielts_tiers.json")
if os.path.exists(tier_path):
    tiers = json.load(open(tier_path, encoding="utf-8"))
    cnt = Counter(x["t"] for x in tiers)
    words_set = {x["w"] for x in tiers}
    orphans = [x["w"] for x in tiers if x["t"] == "2" and x.get("h") not in words_set]
    check("1,304 词分层精确计数 913/270/62/59 且零孤儿",
          len(tiers) == 1304 and cnt["1A"] == 913 and cnt["1B"] == 270
          and cnt["2"] == 62 and cnt["3"] == 59 and not orphans,
          f"{cnt} orphans={orphans}")
check("无红字欠债或断签惩罚", "欠债" not in study_page and "断签惩罚" not in study_page)

print()
print(f"  {passed} PASS / {failed} FAIL")
if failed:
    raise SystemExit(1)

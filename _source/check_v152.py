"""v0.15.2 验收门禁：四档评分专属动效 + 双层叠卡接棒 + 2.4s 撤回胶囊 + 声波发音按钮 + 滚动题号。

跑法：python _source/check_v152.py
"""

import os
import re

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


pub = read(APP, "pubspec.yaml")
profile = read(LIB, "features", "profile", "profile_page.dart")
motion_kit = read(LIB, "app", "widgets", "motion_kit.dart")
session = read(LIB, "features", "study", "study_session_page.dart")
glass = read(LIB, "app", "theme", "liquid_glass.dart")

print("== 1. 版本与基础红线 ==")
check("pubspec 版本 0.15.2+34", "version: 0.15.2+34" in pub)
check("我的页显示 0.15.2 (2034)", "const base = '0.15.2 (2034)';" in profile)
check("GlassRefraction._program 保持赋值", "_program = p" in glass)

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

print("== 2. v0.15.2 新增动效与交互组件 ==")
for cls in ("EasySparkOverlay", "SpeakWaveButton", "RollingCounterText",
            "RatingWaveIcon", "AnimatedCheckIcon"):
    check(f"motion_kit 提供 {cls}", f"class {cls}" in motion_kit)

for sym in ("_PendingRecall", "_RecallCardTransition", "_StaggerRateItem",
            "_CardFeedbackPill", "_UndoCapsule", "_buildRollingProgress",
            "EasySparkOverlay", "SpeakWaveButton", "RatingWaveIcon",
            "AnimatedCheckIcon", "recall-undo-toast", "recall-undo-btn",
            "queue-plus-badge"):
    check(f"学习会话接入 {sym}", sym in session)

check("无 initState 直接读取 MediaQuery（仅限 didChangeDependencies/build）",
      "void initState() {\n    super.initState();\n    _sync(" not in session
      and "void initState() {\n    super.initState();\n    _syncLoop(" not in motion_kit)

check("双层叠卡接棒（+1 与 +2）",
      "_index + 2 < _queue.length" in session and "_index + 1 < _queue.length" in session)
check("StudyProgressLine 保留默认构造与脉冲突变",
      "this.pulseTick = 0" in session and "this.easySheen = false" in session)
check("四档评分挂起撤回（后台/切模式/关闭/斩词均先 flush）",
      session.count("_flushPendingRecall()") >= 6)
check("零新增第三方依赖（未加 lottie/rive/confetti）",
      not any(k in pub for k in ("lottie:", "rive:", "confetti:")))

print()
print(f"  {passed} PASS / {failed} FAIL")
if failed:
    raise SystemExit(1)

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' as fsrs;
import 'package:material_ui/material_ui.dart';
import 'package:mw_english/app/app.dart';
import 'package:mw_english/app/app_defaults.dart';
import 'package:mw_english/app/app_signals.dart';
import 'package:mw_english/app/theme/app_colors.dart';
import 'package:mw_english/app/theme/app_theme.dart';
import 'package:mw_english/data/backup/backup_service.dart';
import 'package:mw_english/data/dao/vocab_book_dao.dart';
import 'package:mw_english/data/models/study_card.dart';
import 'package:mw_english/data/study/fsrs_scheduler.dart';
import 'package:mw_english/data/study/leitner.dart';
import 'package:mw_english/data/study/study_mode.dart';
import 'package:mw_english/data/vocab/ielts_tier_bank.dart';
import 'package:mw_english/features/profile/settings_page.dart';
import 'package:mw_english/features/study/blind_listen_page.dart';
import 'package:mw_english/features/study/study_session_page.dart';
import 'package:mw_english/features/words/quick_screen_page.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Color _over(Color fg, Color bg) => Color.alphaBlend(fg, bg);

StudyCard _mockCard(
  String word, {
  String meaning = 'v. 保护；保存',
  String phonetic = 'prɪˈzɜːv',
  List<String> family = const ['preservation'],
  String conf = 'conserve',
  String bookLabel = '雅思核心',
  bool audioMiss = false,
  int box = 2,
}) {
  return StudyCard(
    wordKey: word.toLowerCase(),
    word: word,
    phonetic: phonetic,
    meaning: meaning,
    meaningEcdict: meaning,
    box: box,
    isNew: false,
    isRetest: false,
    options: const ['选项A', '选项B', '选项C', '选项D'],
    answerIndex: 0,
    bookLabel: bookLabel,
    familyWords: family,
    confusable: conf,
    audioMiss: audioMiss,
    fsrsCard: FsrsScheduler.newCard(word.toLowerCase(),
        now: DateTime.utc(2026, 12, 25, 12)),
  );
}

void main() {
  tearDown(() {
    AppSignals.setThemeMode(ThemeMode.light);
    IeltsTierBank.debugReset();
  });

  group('M1 · A+D 双色主题与 WCAG 对比度', () {
    test('日间 A 默认启用，夜间 D 主按钮必须深墨字 #0F1115（禁白字）', () {
      expect(AppTheme.light.brightness, Brightness.light);
      expect(AppTheme.dark.brightness, Brightness.dark);
      expect(AppPalette.light.background, const Color(0xFFF3F2EE));
      expect(AppPalette.light.surface, const Color(0xFFFAF9F5));
      expect(AppPalette.dark.background, const Color(0xFF0F1115));
      expect(AppPalette.dark.surface, const Color(0xFF181B22));
      expect(AppPalette.dark.primaryBtnBg, const Color(0xFFFF7847));
      expect(AppPalette.dark.primaryBtnFg, const Color(0xFF0F1115));

      // 日间 A：12% 橙 tint 玻璃压在纸底上 + 墨字
      final lightBtnBg =
          _over(AppPalette.light.primaryBtnBg, AppPalette.light.background);
      expect(_contrast(AppPalette.light.primaryBtnFg, lightBtnBg),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(AppPalette.light.textPrimary, AppPalette.light.surface),
          greaterThanOrEqualTo(18.0));
      expect(
        _contrast(
          _over(AppPalette.light.textSecondary, AppPalette.light.surface),
          AppPalette.light.surface,
        ),
        greaterThanOrEqualTo(7.0),
      );

      // 夜间 D：纸白字 ≥ 14:1，次字 ≥ 7:1，主按钮 #FF7847 + #0F1115 ≥ 7:1
      expect(_contrast(AppPalette.dark.textPrimary, AppPalette.dark.surface),
          greaterThanOrEqualTo(14.0));
      expect(_contrast(AppPalette.dark.textSecondary, AppPalette.dark.surface),
          greaterThanOrEqualTo(7.0));
      expect(_contrast(AppPalette.dark.textTertiary, AppPalette.dark.surface),
          greaterThanOrEqualTo(4.5));
      expect(
        _contrast(AppPalette.dark.primaryBtnFg, AppPalette.dark.primaryBtnBg),
        greaterThanOrEqualTo(7.0),
      );
      // 严禁橙底白字（对比度仅 ~2.62）
      expect(
        _contrast(Colors.white, AppPalette.dark.primaryBtnBg),
        lessThan(3.0),
      );
    });

    testWidgets('ThemeSwitchCard 可切换日间 A / 夜间 D 并触发全局重建', (tester) async {
      ThemeMode current = ThemeMode.light;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: current,
          home: Scaffold(
            body: ThemeSwitchCard(
              mode: current,
              onChanged: (m) => current = m,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('theme-opt-dark')));
      expect(current, ThemeMode.dark);

      await tester.pumpWidget(const MwEnglishApp());
      await tester.pump();
      AppSignals.setThemeMode(ThemeMode.dark);
      await tester.pump();
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);
    });
  });

  group('M1 · 主动回忆翻卡与纯听音盲测', () {
    testWidgets('主动回忆默认无选项，翻面后展示释义/易混提醒与 4 档 FSRS 自评', (tester) async {
      RecallRating? rated;
      final session = StudySession(
        cards: [_mockCard('preserve')],
        quota: const DailyQuota(newWords: 0, reviewCap: 20, gapDays: 0),
        newCount: 0,
        reviewCount: 1,
        retestCount: 0,
        learnedToday: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: StudySessionPage(
            debugSessionBuilder: () => session,
            debugOnRate: (_, r) => rated = r,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 正面：无选项、无中文释义
      expect(find.text('preserve'), findsOneWidget);
      expect(find.text('同族 preservation'), findsOneWidget);
      expect(find.text('选项A'), findsNothing);
      expect(find.text('v. 保护；保存'), findsNothing);
      expect(find.byKey(const ValueKey('recall-reveal-btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recall-reveal-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      // 反面：释义 + 易混 + 4 档自评
      expect(find.text('v. 保护；保存'), findsOneWidget);
      expect(find.text('易混 · conserve'), findsOneWidget);
      expect(find.text('忘记'), findsOneWidget);
      expect(find.text('模糊'), findsOneWidget);
      expect(find.text('认识'), findsOneWidget);
      expect(find.text('熟知'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rate-good')));
      await tester.pump();
      expect(rated, RecallRating.good);
    });

    testWidgets('学习会话支持主动回忆 ↔ 四选一双向切换', (tester) async {
      final session = StudySession(
        cards: [_mockCard('preserve')],
        quota: const DailyQuota(newWords: 0, reviewCap: 20, gapDays: 0),
        newCount: 0,
        reviewCount: 1,
        retestCount: 0,
        learnedToday: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: StudySessionPage(debugSessionBuilder: () => session),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('recall-reveal-btn')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('switch-to-choice-btn')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('switch-to-choice-btn')));
      await tester.pump();
      expect(find.text('选出正确的中文意思'), findsOneWidget);
      expect(find.byKey(const ValueKey('switch-to-recall-btn')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('switch-to-recall-btn')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('switch-to-recall-btn')));
      await tester.pump();
      expect(find.byKey(const ValueKey('recall-reveal-btn')), findsOneWidget);
    });

    testWidgets('纯听音盲测：揭晓前严格隐藏英文与中文，未听出触发漏词回调', (tester) async {
      bool? heardResult;
      String spoken = '';
      final accentCalls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: BlindListenPage(
            debugCards: [_mockCard('consensus', meaning: 'n. 共识')],
            pauseSeconds: 2,
            initialAccent: BlindAccent.us,
            setAccent: (tag) async {
              accentCalls.add(tag);
              return true;
            },
            speak: (t) async {
              spoken = t;
              return true;
            },
            onRecord: (_, heard) async => heardResult = heard,
          ),
        ),
      );
      await tester.pump();

      expect(accentCalls, ['en-US']);
      expect(spoken, 'consensus');
      // 揭晓前绝不渲染英文或中文
      expect(find.text('consensus'), findsNothing);
      expect(find.text('n. 共识'), findsNothing);

      // 分块口音：手动切英音后整组切到 en-GB（不随题目随机切）
      await tester.tap(find.byKey(const ValueKey('blind-accent-uk')));
      await tester.pump();
      expect(accentCalls, ['en-US', 'en-GB']);

      await tester.tap(find.byKey(const ValueKey('blind-reveal')));
      await tester.pump();

      expect(find.text('consensus'), findsOneWidget);
      expect(find.text('n. 共识'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('blind-miss')));
      await tester.pump();
      expect(heardResult, isFalse);
      expect(find.textContaining('已标入听觉漏词'), findsOneWidget);
    });
  });

  group('M2 · FSRS-6 强 UTC、只读迁移、逾期阻尼与 20/35 分钟双阈值', () {
    test('Card.toMap() 字段精确往返且强 UTC（兼容 int/double）', () {
      final now = DateTime(2026, 12, 25, 10, 0); // local
      final card = FsrsScheduler.newCard('abandon', now: now);
      expect(card.due.isUtc, isTrue);

      final encoded = FsrsScheduler.encodeCard(card);
      final decoded = FsrsScheduler.decodeCard(encoded)!;
      expect(decoded.cardId, card.cardId);
      expect(decoded.due.isUtc, isTrue);
      expect(decoded.state, fsrs.State.learning);

      // 兼容 JSON int -> double
      final intMapCard = FsrsScheduler.cardFromMap({
        'cardId': 123,
        'state': 2,
        'step': null,
        'stability': 7,
        'difficulty': 5,
        'due': '2026-12-25T10:00:00Z',
        'lastReview': '2026-12-18T10:00:00Z',
      });
      expect(intMapCard.stability, 7.0);
      expect(intMapCard.difficulty, 5.0);
      expect(intMapCard.due.isUtc, isTrue);
    });

    test('leitner_box 1–6 只读迁移到 stability=[1,2,4,7,15,30]', () {
      final expected = [1.0, 2.0, 4.0, 7.0, 15.0, 30.0];
      for (var box = 1; box <= 6; box++) {
        final c = FsrsScheduler.migrateFromLeitnerBox(
          wordKey: 'w$box',
          box: box,
          now: DateTime.utc(2026, 12, 25),
        );
        expect(c.state, fsrs.State.review);
        expect(c.stability, expected[box - 1]);
        expect(c.due.isUtc, isTrue);
        expect(c.lastReview!.isUtc, isTrue);
      }
    });

    test('逾期阻尼：超期 >7 天按 7 天重排且新 due 锚定回真实 nowUtc', () {
      final due = DateTime.utc(2026, 11, 1);
      final last = DateTime.utc(2026, 10, 25);
      final now = DateTime.utc(2026, 12, 1); // 逾期 30 天
      final card = fsrs.Card(
        cardId: 7,
        state: fsrs.State.review,
        stability: 7.0,
        difficulty: 5.0,
        due: due,
        lastReview: last,
      );

      final damping = FsrsScheduler.applyOverdueDamping(card, now);
      expect(damping.damped, isTrue);
      expect(damping.overdueDays, 30);
      expect(damping.effectiveNowUtc, due.add(const Duration(days: 7)));

      final sched = FsrsScheduler();
      final outDamped = sched.review(card, RecallRating.good, now: now);
      final outAt7d =
          sched.review(card, RecallRating.good, now: due.add(const Duration(days: 7)));
      expect(outDamped.damped, isTrue);
      expect(outDamped.card.due.isUtc, isTrue);
      expect(outDamped.card.due.isAfter(now), isTrue);
      expect(outDamped.card.stability, closeTo(outAt7d.card.stability!, 0.0001));
    });

    test('20 分钟温和提醒 + 35 分钟硬熔断判定', () {
      expect(
        isSessionSoftReminded(
          elapsedSeconds: 19 * 60 + 59,
          remindMinutes: AppDefaults.sessionSoftRemindMinutes,
          meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
        ),
        isFalse,
      );
      expect(
        isSessionSoftReminded(
          elapsedSeconds: 20 * 60,
          remindMinutes: AppDefaults.sessionSoftRemindMinutes,
          meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
        ),
        isTrue,
      );
      expect(
        isSessionSoftReminded(
          elapsedSeconds: 34 * 60 + 59,
          remindMinutes: AppDefaults.sessionSoftRemindMinutes,
          meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
        ),
        isTrue,
      );
      expect(
        isSessionSoftReminded(
          elapsedSeconds: 35 * 60,
          remindMinutes: AppDefaults.sessionSoftRemindMinutes,
          meltdownMinutes: AppDefaults.sessionMeltdownMinutes,
        ),
        isFalse,
      );
      expect(
        isSessionMeltedDown(
          elapsedSeconds: 34 * 60 + 59,
          limitMinutes: AppDefaults.sessionMeltdownMinutes,
        ),
        isFalse,
      );
      expect(
        isSessionMeltedDown(
          elapsedSeconds: 35 * 60,
          limitMinutes: AppDefaults.sessionMeltdownMinutes,
        ),
        isTrue,
      );
    });
  });

  group('M3 · 1,304 分层资产、双队列配比、熟词快筛与快照校验', () {
    test('ielts_tiers.json 精确 1,304 词（913/270/62/59）且零孤儿', () {
      final raw = File('assets/data/ielts_tiers.json').readAsStringSync();
      IeltsTierBank.debugLoadFromJson(raw);

      expect(IeltsTierBank.all.length, 1304);
      expect(IeltsTierBank.countByTier('1A'), 913);
      expect(IeltsTierBank.countByTier('1B'), 270);
      expect(IeltsTierBank.countByTier('2'), 62);
      expect(IeltsTierBank.countByTier('3'), 59);

      for (final item in IeltsTierBank.all.where((e) => e.tier == '2')) {
        expect(item.headword, isNotEmpty);
        expect(IeltsTierBank.forWord(item.headword), isNotNull,
            reason: 'Tier 2 ${item.wordKey} 挂靠主词 ${item.headword} 不存在');
      }
    });

    test('双队列默认配比 14+6=20，一方不足自动由另一方补齐', () {
      expect(AppDefaults.defaultCoreQuota, 14);
      expect(AppDefaults.defaultFavQuota, 6);
      final core = [for (var i = 0; i < 30; i++) 'c$i'];
      final fav = [for (var i = 0; i < 10; i++) 'f$i'];
      final mixed = mixDualQueues(
        core: core,
        favorites: fav,
        coreQuota: AppDefaults.defaultCoreQuota,
        favQuota: AppDefaults.defaultFavQuota,
        keyOf: (s) => s,
      );
      expect(mixed.length, 20);
      expect(mixed.where((s) => s.startsWith('c')).length, 14);
      expect(mixed.where((s) => s.startsWith('f')).length, 6);

      final shortFav = ['f0', 'f1'];
      final filled = mixDualQueues(
        core: core,
        favorites: shortFav,
        coreQuota: AppDefaults.defaultCoreQuota,
        favQuota: AppDefaults.defaultFavQuota,
        keyOf: (s) => s,
      );
      expect(filled.length, 20);
      expect(filled.where((s) => s.startsWith('c')).length, 18);
      expect(filled.where((s) => s.startsWith('f')).length, 2);
    });

    testWidgets('熟词快筛批量标已掌握与斩词', (tester) async {
      Set<String> gotM = {};
      Set<String> gotK = {};
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: QuickScreenPage(
            debugItems: const [
              ScreenWordItem(
                wordKey: 'alpha',
                phonetic: 'ˈælfə',
                meaning: 'n. 阿尔法',
                tier: '1A',
                box: 0,
              ),
              ScreenWordItem(
                wordKey: 'beta',
                phonetic: 'ˈbiːtə',
                meaning: 'n. 贝塔',
                tier: '1A',
                box: 0,
              ),
            ],
            onCommit: (m, k) async {
              gotM = Set.of(m);
              gotK = Set.of(k);
              return (mastered: m.length, killed: k.length);
            },
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('screen-master-alpha')));
      await tester.tap(find.byKey(const ValueKey('screen-kill-beta')));
      await tester.pump();

      expect(find.text('批量提交：掌握 1 · 斩 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('screen-commit')));
      await tester.pump();
      expect(gotM, {'alpha'});
      expect(gotK, {'beta'});
    });

    test('BackupService JSON/SQLite 格式校验与防篡改', () {
      const valid = '''
      {
        "format": "mw-english-backup",
        "backupVersion": 1,
        "schemaVersion": 9,
        "tables": {
          "study_record": [{"word_key": "abandon", "box": 3}]
        }
      }
      ''';
      final parsed = BackupService.parseAndValidateJson(valid);
      expect(parsed['study_record']?.single['word_key'], 'abandon');

      expect(
        () => BackupService.parseAndValidateJson('{"format":"other","tables":{}}'),
        throwsA(isA<BackupException>()),
      );

      final fakeSqlite = Uint8List(128);
      final magic = 'SQLite format 3\u0000'.codeUnits;
      for (var i = 0; i < magic.length; i++) {
        fakeSqlite[i] = magic[i];
      }
      expect(BackupService.isSqliteBytes(fakeSqlite), isTrue);
      expect(BackupService.isSqliteBytes(Uint8List.fromList([1, 2, 3])), isFalse);
    });
  });

  group('双端 320px + 真实思源黑体 + 夜间 D 零溢出', () {
    testWidgets('320 宽夜间 D 主动回忆翻卡与 4 档自评零溢出', (tester) async {
      final loader = FontLoader('NotoSansSC')
        ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.otf'))
        ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Bold.otf'));
      await tester.runAsync(() async {
        await loader.load();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final session = StudySession(
        cards: [_mockCard('indispensable', meaning: 'adj. 不可或缺的；绝对必要的')],
        quota: const DailyQuota(newWords: 0, reviewCap: 20, gapDays: 0),
        newCount: 0,
        reviewCount: 1,
        retestCount: 0,
        learnedToday: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.dark,
          home: StudySessionPage(debugSessionBuilder: () => session),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('recall-reveal-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.takeException(), isNull);
    });
  });
}

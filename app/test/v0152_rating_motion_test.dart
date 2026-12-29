import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mw_english/app/theme/app_theme.dart';
import 'package:mw_english/app/widgets/motion_kit.dart';
import 'package:mw_english/data/models/study_card.dart';
import 'package:mw_english/data/study/fsrs_scheduler.dart';
import 'package:mw_english/data/study/leitner.dart';
import 'package:mw_english/features/study/study_session_page.dart';

StudyCard _card(String word, {String meaning = 'n. 混凝土；adj. 具体的'}) => StudyCard(
      wordKey: word,
      word: word,
      phonetic: 'ˈkɒŋkriːt',
      meaning: meaning,
      meaningEcdict: meaning,
      answerIndex: 0,
      options: const ['混凝土；具体的', '度假胜地', '摘要；简报', '等价物'],
      box: 2,
      isNew: false,
      isRetest: false,
      bookLabel: '雅思核心',
      fsrsCard: FsrsScheduler.newCard(
        word.toLowerCase(),
        now: DateTime.utc(2026, 12, 25, 12),
      ),
    );

void main() {
  group('v0.15.2 四档评分专属动效与微细节', () {
    testWidgets('点击「忘记」弹出 +1 与撤回胶囊，点「撤回」恢复原卡与队列长度', (tester) async {
      final rated = <(String, RecallRating)>[];
      final session = StudySession(
        cards: [_card('concrete'), _card('resort'), _card('brief')],
        quota: const DailyQuota(newWords: 0, reviewCap: 20, gapDays: 0),
        newCount: 0,
        reviewCount: 3,
        retestCount: 0,
        learnedToday: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: StudySessionPage(
            debugSessionBuilder: () => session,
            debugOnRate: (c, r) => rated.add((c.wordKey, r)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 翻面并等 4 档按钮错落入场完成
      await tester.tap(find.byKey(const ValueKey('recall-reveal-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 520));

      expect(find.byKey(const ValueKey('rate-again')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rate-again')));
      await tester.pump();
      expect(rated, [('concrete', RecallRating.again)]);
      expect(find.byKey(const ValueKey('recall-undo-toast')), findsOneWidget);
      expect(find.text('已记为「忘记」'), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-plus-badge')), findsOneWidget);

      // 320ms 离场推进到第 2 张 resort
      await tester.pump(const Duration(milliseconds: 360));
      expect(find.text('resort'), findsWidgets);

      // 点击「撤回」退回 concrete 且撤回胶囊消失
      await tester.tap(find.byKey(const ValueKey('recall-undo-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(const ValueKey('recall-undo-toast')), findsNothing);
      expect(find.text('concrete'), findsWidgets);
      expect(find.byKey(const ValueKey('rate-good')), findsOneWidget);
    });

    testWidgets('320px 宽 + 真实思源黑体 + 夜间 D 下四档带图标按钮零溢出', (tester) async {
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
        cards: [_card('indispensable', meaning: 'adj. 不可或缺的；绝对必要的')],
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
      await tester.tap(find.byKey(const ValueKey('recall-reveal-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 520));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('rate-easy')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
    });

    testWidgets('减少动画下 SpeakWaveButton / EasySparkOverlay / RollingCounterText 正常且零异常',
        (tester) async {
      var spark = 0;
      var count = 1;
      var speaking = false;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            disableAnimations: true,
          ),
          child: MaterialApp(
            theme: AppTheme.light,
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Column(
                  children: [
                    SpeakWaveButton(
                      speaking: speaking,
                      onTap: () => setState(() => speaking = !speaking),
                    ),
                    RollingCounterText(
                      value: count,
                      style: const TextStyle(fontSize: 14),
                    ),
                    SizedBox(
                      width: 200,
                      height: 80,
                      child: EasySparkOverlay(triggerKey: spark),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        spark++;
                        count++;
                      }),
                      child: const Text('go'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byType(SpeakWaveButton));
      await tester.tap(find.text('go'));
      await tester.pump();
      expect(find.text('2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('StudyProgressLine 支持 pulseTick 与 easySheen 且兼容默认调用', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SizedBox(
              width: 280,
              child: StudyProgressLine(
                value: 0.6,
                pulseTick: 1,
                easySheen: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}

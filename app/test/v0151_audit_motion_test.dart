import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mw_english/app/theme/app_colors.dart';
import 'package:mw_english/app/theme/app_theme.dart';
import 'package:mw_english/app/widgets/motion_kit.dart';
import 'package:mw_english/data/backup/backup_service.dart';
import 'package:mw_english/data/dao/word_dao.dart';
import 'package:mw_english/data/import/word_list_parser.dart';
import 'package:mw_english/data/lookup/lookup_service.dart';
import 'package:mw_english/data/models/word_detail.dart';
import 'package:mw_english/data/models/word_entry.dart';
import 'package:mw_english/data/study/choice_options.dart';
import 'package:mw_english/data/study/fsrs_scheduler.dart';
import 'package:mw_english/data/study/leitner.dart';
import 'package:mw_english/features/lookup/lookup_page.dart';

class _FakeLookupStore implements LookupStore {
  @override
  Future<void> addToLibrary(String wordKey, String meaning) async {}

  @override
  Future<WordDetail?> resolve(String wordKey) async {
    return WordDetail(
      wordKey: wordKey,
      word: wordKey,
      phonetic: 'læb',
      meaningPdf: '',
      pdfTruncated: false,
      meaningEcdict: wordKey == 'lab' ? 'n. 实验室' : 'n. 标签；vt. 贴标签',
      pos: 'n',
      tag: '',
      collins: 3,
      no: null,
      box: null,
      isAdded: false,
      killed: false,
      starred: false,
      forms: const [],
      synonyms: const [],
      nearWords: const [],
    );
  }

  @override
  Future<LookupHits> search(String query) async {
    if (query == 'lab') {
      return const LookupHits(
        query: 'lab',
        dict: [
          DictEntry(
            word: 'lab',
            phonetic: 'læb',
            translation: 'n. 实验室',
            pos: 'n',
            tag: '',
            collins: 3,
            frq: 2089,
          ),
          DictEntry(
            word: 'label',
            phonetic: 'ˈleɪbl',
            translation: 'n. 标签；vt. 贴标签',
            pos: 'n',
            tag: '',
            collins: 3,
            frq: 2619,
          ),
        ],
      );
    }
    return LookupHits.empty(query);
  }
}

void main() {
  group('释义质量与四选一防泄答案', () {
    test('cleanOption 剥离 phr./link-v./（读作/…/）', () {
      expect(cleanOption('phr. 利用；欺骗'), '利用；欺骗');
      expect(cleanOption('link-v. 保持不变'), '保持不变');
      expect(cleanOption('n. 侮辱的言辞（读作/ˈɪnsʌlt/）'), '侮辱的言辞');
      expect(shortGloss('[口语]'), '[口语]');
      expect(shortGloss('[口语]\nn. 正常意思'), '正常意思');
    });

    test('buildRichMeaning 补全截断与单薄 PDF 并后置领域标签', () {
      final concrete = buildRichMeaning(
        pdf: 'adj. 具体的',
        ecdict: '[计] 混凝土结构\nn. 凝结物, 混凝土\na. 具体的, 实在的\nv. 用混凝土浇筑',
      );
      expect(concrete.contains('混凝土'), isTrue);
      expect(concrete.indexOf('混凝土') < concrete.indexOf('[计]'), isTrue);

      final truncated = buildRichMeaning(
        pdf: 'v. 导致，敦促；鼓励…',
        ecdict: 'n. 激励, 提示\na. 迅速的\nvt. 鼓动, 提示',
        pdfTruncated: true,
      );
      expect(truncated.startsWith('n. 激励'), isTrue);
      expect(truncated.contains('a. 迅速的'), isTrue);
    });
  });

  group('词表解析 / LIKE 转义 / 配额 / FSRS 防御', () {
    test('重复词补释义后的续行不覆写末尾正常词', () {
      final out = parseWordLines([
        '1. abandon',
        '2. benefit n. 益处',
        '3. abandon v. 放弃',
        '；抛弃',
      ]);
      expect(out.words.length, 2);
      expect(out.words[0].word, 'abandon');
      expect(out.words[0].meaning.contains('抛弃'), isTrue);
      expect(out.words[1].word, 'benefit');
      expect(out.words[1].meaning, 'n. 益处');
    });

    test('fine art 不再被误拆为 word=fine meaning=art', () {
      final out = parseWordLines(['fine art n. 美术']);
      expect(out.words.length, 1);
      expect(out.words.first.word, 'fine art');
    });

    test('WordDao.escapeLike 正确转义通配符', () {
      expect(WordDao.escapeLike(r'100%_a\b'), r'100\%\_a\\b');
    });

    test('Leitner.quota base < 3 不抛 ArgumentError', () {
      final q = Leitner.quota(
        lastStudyAt: DateTime(2026, 1, 1),
        now: DateTime(2026, 1, 20),
        base: 0,
      );
      expect(q.newWords, 0);
      final q2 = Leitner.quota(
        lastStudyAt: DateTime(2026, 1, 1),
        now: DateTime(2026, 1, 20),
        base: 2,
      );
      expect(q2.newWords, 2);
    });

    test('FsrsScheduler.cardFromMap 容忍损坏数值与 364 天显示 11月', () {
      final card = FsrsScheduler.cardFromMap({
        'cardId': 1,
        'state': 2,
        'stability': 0,
        'difficulty': 999,
        'due': '2026-12-29T00:00:00Z',
      });
      expect(card.stability, 1.0);
      expect(card.difficulty, 5.0);
      expect(FsrsScheduler.formatInterval(const Duration(days: 364)), '11月');
    });

    test('BackupService 拒绝 study_record 字符串数值字段', () {
      const badJson =
          '{"format":"mw-english-backup","tables":{"study_record":[{"word_key":"a","due_at":"bad"}]}}';
      expect(
        () => BackupService.parseAndValidateJson(badJson),
        throwsA(isA<BackupException>()),
      );
    });

    test('日间 wrongPink 满足清晰对比度（>4.5:1）', () {
      final lumPink = AppPalette.light.wrongPink.computeLuminance();
      final lumBg = AppPalette.light.surface.computeLuminance();
      final ratio = (lumBg + 0.05) / (lumPink + 0.05);
      expect(ratio, greaterThan(4.5));
    });
  });

  group('查词防抢跳与动效组件回归', () {
    testWidgets('输入 lab 只出候选不直接盖掉 label；回车才展开详情', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: LookupPage(service: LookupService(store: _FakeLookupStore())),
        ),
      );
      await tester.enterText(find.byType(TextField), 'lab');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('lookup-candidates')), findsOneWidget);
      expect(find.byKey(const ValueKey('lookup-hit-label')), findsOneWidget);
      expect(find.byKey(const ValueKey('lookup-word')), findsNothing);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lookup-word')), findsOneWidget);
    });

    testWidgets('320px 宽屏 + 减少动画下全部新动效组件零溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var seg = '1A';
      var flipped = false;
      var vanishTick = 0;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            disableAnimations: true,
          ),
          child: MaterialApp(
            theme: AppTheme.dark,
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    SlidingSegmented<String>(
                      items: const [
                        (value: '1A', label: 'Tier 1A', key: ValueKey('seg-1a')),
                        (value: '1B', label: 'Tier 1B', key: ValueKey('seg-1b')),
                        (value: 'miss', label: '听觉漏词', key: ValueKey('seg-m')),
                      ],
                      selected: seg,
                      onChanged: (v) => setState(() => seg = v),
                    ),
                    const SizedBox(height: 12),
                    Stack(
                      children: [
                        FlipCard3D(
                          flipped: flipped,
                          front: const SizedBox(height: 80, child: Text('front')),
                          back: const SizedBox(height: 80, child: Text('back')),
                        ),
                        Positioned.fill(
                          child: VanishParticleOverlay(triggerKey: vanishTick),
                        ),
                      ],
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        flipped = !flipped;
                        vanishTick++;
                      }),
                      child: const Text('toggle'),
                    ),
                    SonarPulseButton(active: true, progress: 0.6, onTap: () {}),
                    const ScoreRevealRing(percent: 85, size: 160),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('seg-1b')));
      await tester.tap(find.text('toggle'));
      await tester.pump();
      expect(find.text('back'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

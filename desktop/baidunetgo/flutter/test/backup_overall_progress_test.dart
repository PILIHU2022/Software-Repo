/// 备份卡片主体显示的是**整体进度**，不是当前那个文件的字节比例，也不是
/// 扫描期间不断增长的已发现文件数：
///
/// - 后端给了 `plan`（>0）时，已处理 = `plan - remaining`（与后端 remaining
///   口径一致，含已取消的算已处理），分母固定用 `plan`；本轮结束（非暂停）
///   时按完成 100% 展示。
/// - `plan` 为 0（扫描早期 / 老后端）时，运行中一律 0%，文案改成「已扫描
///   N 个文件」——以前回退到 `(uploaded + skipped + failed) / files`，扫描
///   阶段会先冲到接近 100%，plan 一到位又掉回去。
/// - 结果始终夹在 0..1，plan 为 0 时不做除法；百分比向下取整，未完成不提前
///   显示 100%。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/design/backup_status_card.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: const MediaQueryData(size: Size(430, 900)),
      child: Scaffold(body: child),
    ),
  );
}

/// 单文件字节比例故意设成 60%（3/5 MB），用来确认卡片不拿它当整体进度。
BackupStatus backupWith({
  bool running = true,
  bool paused = false,
  int plan = 0,
  int remaining = 0,
  int files = 100,
  int uploaded = 40,
  int skipped = 2,
  int failed = 0,
}) => BackupStatus(
  running: running,
  paused: paused,
  plan: plan,
  remaining: remaining,
  progress: BackupProgress(
    folder: '照片',
    file: '照片/IMG_001.jpg',
    remote: '/备份/照片/IMG_001.jpg',
    done: 3 << 20,
    total: 5 << 20,
    files: files,
    uploaded: uploaded,
    skipped: skipped,
    failed: failed,
  ),
);

Future<void> pumpCard(WidgetTester tester, BackupStatus backup) async {
  await tester.pumpWidget(wrap(BackupProgressCard(backup: backup)));
  await tester.pump();
}

/// 卡片大号百分比（只找 `NN%` 这一处，避免把文件的字节比例算进来）。
int shownPercent(WidgetTester tester) {
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? '')
      .where((s) => RegExp(r'^\d+%$').hasMatch(s))
      .toList();
  expect(texts, hasLength(1), reason: '卡片应只有一个整体百分比');
  return int.parse(texts.single.replaceAll('%', ''));
}

void main() {
  testWidgets('plan 为 0 的扫描阶段一律 0%，不按已发现文件数虚增', (tester) async {
    await pumpCard(tester, backupWith());
    expect(shownPercent(tester), 0);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('已扫描 100 个文件'), findsOneWidget);
    expect(find.text('42%'), findsNothing);
    expect(find.textContaining('已处理 42 / 100'), findsNothing);
    // 单文件字节比例（60%）不参与整体进度。
    expect(find.text('60%'), findsNothing);
    // plan 为 0 时不显示「剩余 N 项」。
    expect(find.textContaining('剩余'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plan 为 0 时 uploaded / skipped 再高也不显示接近 100%', (tester) async {
    // 旧算法会算成 (95+4)/100 = 99%，然后 plan 到位后掉回去。
    await pumpCard(tester, backupWith(uploaded: 95, skipped: 4, files: 100));
    expect(shownPercent(tester), 0);
    expect(find.text('已扫描 100 个文件'), findsOneWidget);
    expect(find.text('99%'), findsNothing);
    expect(find.textContaining('已处理 99'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plan > 0 时按 plan - remaining / plan 算整体进度', (tester) async {
    await pumpCard(tester, backupWith(plan: 100, remaining: 58, files: 100));
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    expect(find.text('剩余 58 项'), findsOneWidget);
    expect(find.text('60%'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plan > 0 时不被扫描中很小的 files 误导', (tester) async {
    // files 远小于 plan：旧算法会算成 42/10 再夹到 100%，这里应仍是 42%。
    await pumpCard(tester, backupWith(plan: 100, remaining: 58, files: 10));
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 10 个文件'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('remaining 等于 plan 时是 0%，跑完 remaining 为 0 时是 100%', (
    tester,
  ) async {
    await pumpCard(tester, backupWith(plan: 100, remaining: 100, files: 10));
    expect(find.text('0%'), findsOneWidget);
    expect(find.textContaining('已处理 0 / 100 个文件'), findsOneWidget);
    expect(find.textContaining('已扫描'), findsNothing);

    // 最终状态：running=false、remaining=0，全部算已处理。
    await pumpCard(
      tester,
      backupWith(
        running: false,
        plan: 100,
        remaining: 0,
        files: 10,
        uploaded: 90,
        skipped: 5,
        failed: 5,
      ),
    );
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('已处理 100 / 100 个文件'), findsOneWidget);
    expect(find.textContaining('剩余'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本轮结束（非暂停）时即使 remaining 残留也按完成 100% 展示', (tester) async {
    await pumpCard(
      tester,
      backupWith(running: false, plan: 100, remaining: 7, files: 10),
    );
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('已处理 100 / 100 个文件'), findsOneWidget);
    expect(find.textContaining('剩余'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paused 时保留已完成比例，不按结束算 100%', (tester) async {
    // 后端的 paused 状态可能带 running=false 或 running=true，两种都按暂停
    // 处理：保留暂停那一刻的完成比例。
    for (final running in const [false, true]) {
      await pumpCard(
        tester,
        backupWith(
          running: running,
          paused: true,
          plan: 100,
          remaining: 58,
          files: 100,
        ),
      );
      expect(find.text('42%'), findsOneWidget, reason: 'running=$running');
      expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
      expect(find.text('100%'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('finished 夹在 0..plan，异常 remaining 不会越界', (tester) async {
    // remaining 比 plan 还大：finished 夹到 0。
    await pumpCard(tester, backupWith(plan: 100, remaining: 120, files: 100));
    expect(find.text('0%'), findsOneWidget);
    expect(find.textContaining('已处理 0 / 100 个文件'), findsOneWidget);

    // remaining 为负：finished 夹到 plan，不会超过 100%。
    await pumpCard(tester, backupWith(plan: 100, remaining: -5, files: 100));
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('已处理 100 / 100 个文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('从 0% 起步：plan 0 -> 100 的切换全程单调不减', (tester) async {
    final states = <BackupStatus>[
      // 扫描早期：plan 还没给，已发现 100 个、已完成计数已经很高也不能虚增。
      backupWith(files: 100, uploaded: 40, skipped: 2),
      // 扫描继续：files 变大，仍保持 0%。
      backupWith(files: 150, uploaded: 80, skipped: 20),
      // 扫描结束、刚开始处理：plan 到位但一个文件都还没处理完。
      backupWith(
        plan: 100,
        remaining: 100,
        files: 150,
        uploaded: 0,
        skipped: 0,
      ),
      backupWith(plan: 100, remaining: 90, files: 150, uploaded: 5, skipped: 5),
      backupWith(
        plan: 100,
        remaining: 58,
        files: 150,
        uploaded: 30,
        skipped: 10,
      ),
      // 还剩 1 个：按 99% 展示，不提前到 100%。
      backupWith(
        plan: 100,
        remaining: 1,
        files: 150,
        uploaded: 80,
        skipped: 19,
      ),
      backupWith(
        plan: 100,
        remaining: 0,
        files: 150,
        uploaded: 81,
        skipped: 19,
      ),
      // 本轮结束。
      backupWith(
        running: false,
        plan: 100,
        remaining: 0,
        files: 150,
        uploaded: 81,
        skipped: 19,
      ),
    ];
    final percents = <int>[];
    for (final state in states) {
      await pumpCard(tester, state);
      percents.add(shownPercent(tester));
      expect(tester.takeException(), isNull);
    }
    expect(percents, [0, 0, 0, 10, 42, 99, 100, 100]);
    for (var i = 1; i < percents.length; i++) {
      expect(
        percents[i],
        greaterThanOrEqualTo(percents[i - 1]),
        reason: '进度不能倒退：$percents',
      );
    }
  });
}

/// 框选/多选后文件清单上方的 [SelectionBar]（真实用法见 screens/files.dart）
/// 在手机竖屏宽度下不能横向溢出：计数和关闭固定在两头，中间的操作按钮横向滚动。
///
/// 用户反馈的是 320～360 dp：整行放不下"已选 N 项 + 6 个操作 + 关闭"，旧实现用
/// Spacer 硬排，Row 会画出黄色溢出条纹。这里直接 pump 选择条本身，外面套一层和
/// FilesScreen 一样的满宽 Column，几何与真实外壳一致。
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// files.dart 里选择条的 6 个操作，顺序和图标都照抄。
const List<IconData> _actionIcons = [
  Icons.download_rounded,
  Icons.drive_file_move_rounded,
  Icons.copy_rounded,
  Icons.share_rounded,
  Icons.select_all_rounded,
  Icons.delete_outline_rounded,
];

const List<String> _actionTooltips = ['下载', '移动到…', '复制到…', '分享', '全选', '删除'];

List<Widget> _actionButtons([ValueChanged<String>? onAction]) => [
  for (var i = 0; i < _actionIcons.length; i++)
    BngIconButton(
      _actionIcons[i],
      tooltip: _actionTooltips[i],
      onPressed: onAction == null ? () {} : () => onAction(_actionTooltips[i]),
    ),
];

/// 选择条里那个横向滚动的操作区（只 pump 了选择条，所以全树只有一个）。
Finder get _scrollView => find.byType(SingleChildScrollView);

Finder get _scrollable =>
    find.descendant(of: _scrollView, matching: find.byType(Scrollable));

/// 按图标找按钮本身（InkWell 的矩形就是整个圆形按钮），比 tooltip 的几何可靠。
Finder _buttonWith(IconData icon) =>
    find.ancestor(of: find.byIcon(icon), matching: find.byType(InkWell));

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

/// 把操作区拖到底。窄屏最多差几十像素，400 足够；Clamping 物理会停在末端。
Future<void> _scrollActionsToEnd(WidgetTester tester) async {
  await tester.drag(_scrollable, const Offset(-400, 0));
  await tester.pumpAndSettle();
}

/// 在 [size] 逻辑像素（dpr=1，方便直接和 dp 比）下 pump 选择条本身。
Future<void> _pumpSelectionBar(
  WidgetTester tester,
  Size size, {
  ValueChanged<String>? onAction,
}) async {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final store = AppStore();
  addTearDown(store.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: bngTheme.toThemeData(),
      home: Scaffold(
        // 和 FilesScreen 一样放在页面顶部的 Column 里：选择条拿满宽度。
        body: Column(
          children: [
            SelectionBar(
              store: store,
              count: 3,
              children: _actionButtons(onAction),
            ),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
      ),
    ),
  );
}

void main() {
  for (final size in const [Size(320, 640), Size(360, 800)]) {
    final width = size.width.toInt();
    final taps = <String>[];
    testWidgets('${width}dp 窄屏：选择条不溢出，计数/关闭固定，操作能滚到最后', (tester) async {
      await _pumpSelectionBar(tester, size, onAction: taps.add);

      // RenderFlex 溢出会以 FlutterError report 出来，takeException 能拿到。
      expect(tester.takeException(), isNull);

      // 6 个操作都在树里（横向滚动会把它们整段 build 出来，只是一开始裁在视口外）。
      for (final tooltip in _actionTooltips) {
        expect(find.byTooltip(tooltip), findsOneWidget);
      }
      expect(find.text('已选 3 项'), findsOneWidget);
      expect(find.byTooltip('取消选择'), findsOneWidget);

      // 中间是横向滚动区，不是把整行挤爆。
      expect(_scrollView, findsOneWidget);
      expect(
        tester.widget<SingleChildScrollView>(_scrollView).scrollDirection,
        Axis.horizontal,
      );
      expect(_scrollable, findsOneWidget);
      final position = tester.state<ScrollableState>(_scrollable).position;
      expect(
        position.maxScrollExtent,
        greaterThan(0),
        reason: '$width dp 放不下 6 个操作，应该可以横向滚动',
      );

      final viewport = _rect(tester, _scrollView);
      final lastButton = _buttonWith(Icons.delete_outline_rounded);
      expect(
        _rect(tester, lastButton).right,
        greaterThan(viewport.right),
        reason: '滚动前最后一个操作应在视口右侧之外（被裁住，而不是画出整行）',
      );
      final chipBefore = _rect(tester, find.text('已选 3 项'));
      final closeBefore = _rect(tester, _buttonWith(Icons.close_rounded));

      await _scrollActionsToEnd(tester);
      expect(tester.takeException(), isNull);

      // 滚到底后最后一个操作完整落在视口里，点得到。
      final lastAfter = _rect(tester, lastButton);
      expect(lastAfter.left, greaterThanOrEqualTo(viewport.left - 0.01));
      expect(
        lastAfter.right,
        lessThanOrEqualTo(viewport.right + 0.01),
        reason: '滚到底后最后一个操作应完整可见',
      );

      // 计数和关闭固定在两头，不跟着操作区滚走。
      final chipAfter = _rect(tester, find.text('已选 3 项'));
      final closeAfter = _rect(tester, _buttonWith(Icons.close_rounded));
      expect(chipAfter.left, moreOrLessEquals(chipBefore.left, epsilon: 0.01));
      expect(chipAfter.top, moreOrLessEquals(chipBefore.top, epsilon: 0.01));
      expect(
        closeAfter.left,
        moreOrLessEquals(closeBefore.left, epsilon: 0.01),
      );
      expect(
        closeAfter.right,
        moreOrLessEquals(closeBefore.right, epsilon: 0.01),
      );
      expect(closeAfter.left, greaterThanOrEqualTo(0));
      expect(
        closeAfter.right,
        lessThanOrEqualTo(size.width + 0.01),
        reason: '关闭按钮不能超出屏幕',
      );

      // 滚到位的操作真的点得到（不只是画出来）。
      await tester.tap(lastButton);
      await tester.pumpAndSettle();
      expect(taps, contains('删除'), reason: '滚到底后最后一个操作应该能点');
    });
  }

  testWidgets('900dp 宽屏：操作全部可见，不需要滚动', (tester) async {
    await _pumpSelectionBar(tester, const Size(900, 600));

    expect(tester.takeException(), isNull);
    expect(find.text('已选 3 项'), findsOneWidget);
    for (final tooltip in _actionTooltips) {
      expect(find.byTooltip(tooltip), findsOneWidget);
    }

    final position = tester.state<ScrollableState>(_scrollable).position;
    expect(position.maxScrollExtent, 0.0, reason: '宽屏放得下，不该出现滚动');

    final viewport = _rect(tester, _scrollView);
    expect(
      _rect(tester, _buttonWith(Icons.delete_outline_rounded)).right,
      lessThanOrEqualTo(viewport.right + 0.01),
    );
    // 关闭按钮仍然贴在右端（窄屏的收紧不能带到宽屏上来）。
    expect(
      _rect(tester, _buttonWith(Icons.close_rounded)).right,
      lessThanOrEqualTo(900.0),
    );
  });
}

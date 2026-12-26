/// 列表行的"按住 0.5 秒进入框选、1 秒弹操作菜单"手势（语义对齐
/// DragSelectRecyclerView 的 long-press activation）：
///
/// - 按住满 0.5 秒只给震动提示、进入"框选待命"，界面上什么都不变；
/// - 之后竖向滑过 8 px 进入滑动框选（锚点 + 手指所在行的连续区间，松手才
///   显示选择条），贴着上下边缘会自动滚动，滚动快慢跟着手指的竖向速度；
/// - 从按下算起满 1 秒还没滑，直接弹出该条目的操作菜单，不用等松手；
/// - 0.5～1 秒之间没滑就松手，只当"激活了框选又放弃"：保持原选中项不变，
///   不弹菜单（操作菜单已经归 1 秒那条路）。
///
/// 这些用例都按真实几何算期望：行高 68、列表顶部留白 4（见
/// lib/screens/files.dart 的 _rowExtent 与 BngSpace.xs）。所以从某行文字的
/// 中心往下拖 136（正好两行）落在往下第 2 行，往下拖 200 落在往下第 3 行。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const int fileCount = 40;

AppStore makeStore() {
  final store = AppStore();
  store.listing = ListingState(dir: '/', files: [
    for (var i = 0; i < fileCount; i++)
      BngFile(
          name: 'file$i.txt',
          path: '/file$i.txt',
          isDir: false,
          size: 10 * (i + 1)),
  ]);
  return store;
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(
      // 和真正的外壳一样：store 一通知就重建整棵树。
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => FilesScreen(store: store),
      ),
    ),
  );
}

/// 文件列表是页面里最后一个 Scrollable（前面还有工具栏、面包屑两个横向列表）。
Finder get fileListFinder => find.byType(Scrollable).last;

double listScroll(WidgetTester tester) =>
    tester.state<ScrollableState>(fileListFinder).position.pixels;

int indexOfFile(AppStore store, String name) =>
    store.visibleFiles.indexWhere((f) => f.name == name);

/// 显示顺序里 [a] 到 [b]（含两端）的路径集合。
Set<String> pathsBetween(int a, int b) {
  final lo = a <= b ? a : b;
  final hi = a <= b ? b : a;
  return {for (var i = lo; i <= hi; i++) '/file$i.txt'};
}

/// 在某点上按住 0.6 秒（框选门限正好 500 ms），返回还按着的手势。
Future<TestGesture> holdAt(WidgetTester tester, Offset position) async {
  final gesture = await tester.startGesture(position);
  await tester.pump(const Duration(milliseconds: 600));
  return gesture;
}

/// 详情菜单已经 Open 时，等它完成入场动画。
Future<void> pumpDialog(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// 按住行、把手指滑到列表下边缘之外，然后每帧喂一次竖向位移（带时间戳，
/// 否则测试里事件的 timeStamp 都是 0，手指速度算不出来），返回总滚动距离
/// 和松手前一刻的选择（用来比较快慢两次实验选到了多远）。
Future<({double pixels, int last})> edgeDragScroll(
    WidgetTester tester,
    {required double stepPerFrame}) async {
  final store = makeStore();
  // 先把上一棵树的 Element 拆掉：同一个测试里第二次 pumpWidget 同类型 widget
  // 会复用 FilesScreen 的 State，旧的 ScrollController 位置会带过来。
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  await tester.pumpWidget(wrap(store));
  await tester.pump();

  final rect = tester.getRect(fileListFinder);
  final press = tester.getCenter(find.text('file1.txt'));
  final gesture = await holdAt(tester, press);
  // 手指停在列表下边缘以下 8 px（越靠外滚动越快，两次实验的起点一致）。
  await gesture.moveBy(Offset(0, rect.bottom - press.dy + 8));
  await tester.pump();
  expect(listScroll(tester), 0, reason: '刚开始贴边时还没滚动');

  for (var i = 0; i < 20; i++) {
    await gesture.moveBy(Offset(0, stepPerFrame),
        timeStamp: Duration(milliseconds: 16 * (i + 1)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  final pixels = listScroll(tester);
  expect(store.selection.length, greaterThan(1), reason: '框选应该一直在扩');
  final last = lastSelectedIndex(store, store.selection);

  await gesture.up();
  await tester.pump();
  expect(find.byType(SelectionBar), findsOneWidget);
  store.dispose();
  return (pixels: pixels, last: last);
}

/// 选择里最靠下的一行（按显示顺序），没选任何行时返回 -1。
int lastSelectedIndex(AppStore store, Set<String> selection) {
  var last = -1;
  for (var i = 0; i < store.visibleFiles.length; i++) {
    if (selection.contains(store.visibleFiles[i].path)) last = i;
  }
  return last;
}

void main() {
  testWidgets('按住 0.5 秒再下滑：从锚点连成一段，拖动中不显示选择条', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    final anchor = indexOfFile(store, 'file2.txt');
    final gesture =
        await holdAt(tester, tester.getCenter(find.text('file2.txt')));
    expect(store.selection, isEmpty, reason: '按住 0.5 秒只是进入框选待命，不该选中任何行');
    expect(find.text('位置'), findsNothing, reason: '还没到 1 秒，不弹菜单');

    await gesture.moveBy(const Offset(0, 200));
    await tester.pump();

    // 200 px = 两行多一点，按下点在行的上半部，所以落到往下第 3 行。
    final expected = pathsBetween(anchor, anchor + 3);
    expect(store.selection, expected, reason: '拖动中选择的区间不对');
    expect(find.byType(SelectionBar), findsNothing,
        reason: '拖动框选期间选择条不能出现（它插进布局会让行错位）');
    expect(find.text('位置'), findsNothing, reason: '拖动过就不该弹详情菜单');

    // 开始滑动时就该取消"1 秒弹菜单"的计时器：继续按住超过 1 秒也不弹。
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('位置'), findsNothing,
        reason: '进入框选后 1 秒菜单计时器必须已经取消');
    expect(store.selection, expected, reason: '框选期间选择不该被计时器改掉');

    await gesture.up();
    await tester.pump();

    expect(find.byType(SelectionBar), findsOneWidget, reason: '松手后选择条应该出现');
    expect(find.text('位置'), findsNothing, reason: '拖动过就不该弹详情菜单');
    expect(store.selection, expected, reason: '松手后选择应该保留');
    store.dispose();
  });

  testWidgets('按住 0.5 秒再上滑：选中锚点上方的行', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    final anchor = indexOfFile(store, 'file4.txt');
    final gesture =
        await holdAt(tester, tester.getCenter(find.text('file4.txt')));
    await gesture.moveBy(const Offset(0, -136));
    await tester.pump();

    // 上滑 136 = 两行，锚点在下面，区间是 锚点-2 … 锚点。
    expect(store.selection, pathsBetween(anchor, anchor - 2));
    expect(store.selection, contains('/file4.txt'));

    await gesture.up();
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget);
    expect(find.text('位置'), findsNothing);
    expect(store.selection, pathsBetween(anchor, anchor - 2));
    store.dispose();
  });

  testWidgets('按住不动到 1 秒：不用松手就弹详情菜单，松手不重复弹', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    final gesture =
        await holdAt(tester, tester.getCenter(find.text('file1.txt')));
    expect(find.text('位置'), findsNothing, reason: '0.6 秒还没到菜单时间');

    // 长按成立（0.5 秒）后再等 0.5 秒：从按下算起满 1 秒。
    await tester.pump(const Duration(milliseconds: 500));
    await pumpDialog(tester);

    expect(find.text('位置'), findsOneWidget, reason: '按住 1 秒不滑就该弹操作菜单');
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(store.selection, isEmpty, reason: '没滑动就不该选中任何行');
    expect(find.byType(SelectionBar), findsNothing);

    // 菜单已经打开、按住状态已经结束：抬手不能再弹一次。
    await gesture.up();
    await tester.pump();
    expect(find.text('位置'), findsOneWidget, reason: '松手不该重复弹菜单');
    store.dispose();
  });

  testWidgets('按住 0.6 秒就松手：不弹菜单，也不改变原有选择', (tester) async {
    final store = makeStore();
    store.setSelection({'/file9.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget);

    final gesture =
        await holdAt(tester, tester.getCenter(find.text('file2.txt')));
    await gesture.up();
    await pumpDialog(tester);

    expect(find.text('位置'), findsNothing,
        reason: '0.5～1 秒之间没滑就松手只是激活了框选又放弃，不弹菜单');
    expect(store.selection, {'/file9.txt'}, reason: '原有选择不该被改变');
    expect(find.byType(SelectionBar), findsOneWidget);
    store.dispose();
  });

  testWidgets('快速点按不弹菜单：桌面端只是选中该行', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.tap(find.text('file2.txt'));
    // 行上还挂着双击识别器，单击要等 300 ms 的双击窗口过去才落地。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.text('位置'), findsNothing, reason: '快速点按不该弹详情菜单');
    expect(store.selection, {'/file2.txt'}, reason: '桌面端点按是选中');
    expect(find.byType(SelectionBar), findsOneWidget);
    store.dispose();
  });

  testWidgets('快速竖向滑动只滚动列表：不选中、不弹菜单', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.drag(fileListFinder, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(listScroll(tester), greaterThan(0), reason: '快速上滑应该滚动列表');
    expect(store.selection, isEmpty, reason: '快速滑动不该选中任何行');
    expect(find.text('位置'), findsNothing);
    expect(find.byType(SelectionBar), findsNothing);
    store.dispose();
  });

  testWidgets('已有选择时按住滑动：旧选择保留，并并入新区间', (tester) async {
    final store = makeStore();
    store.setSelection({'/file9.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget);

    final anchor = indexOfFile(store, 'file1.txt');
    final gesture =
        await holdAt(tester, tester.getCenter(find.text('file1.txt')));
    // 两步走：先跨过 8 px 的进入门限，再滑满两行。如果拖动一开始就把本来就
    // 显示着的选择条藏掉（列表会跟着上移约一条行高），第二步的落点就会多
    // 选一行，这条断言能抓住那种回归。
    await gesture.moveBy(const Offset(0, 8));
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget,
        reason: '开始拖动前已有选择条时，它必须全程留在原地，列表不能跳');
    await gesture.moveBy(const Offset(0, 128));
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget);

    final expected = pathsBetween(anchor, anchor + 2)..add('/file9.txt');
    expect(store.selection, expected, reason: '选择应是 原有选择 ∪ 锚点区间');

    await gesture.up();
    await tester.pump();
    expect(store.selection, contains('/file9.txt'), reason: '松手后原有选择要留着');
    expect(store.selection, expected);
    store.dispose();
  });

  testWidgets('滚动之后再按住滑动：行号按当前滚动位置换算', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.drag(fileListFinder, const Offset(0, -340));
    await tester.pump(const Duration(milliseconds: 300));
    final offset = listScroll(tester);
    expect(offset, greaterThan(200), reason: '先要把列表滚下去');

    final anchor = indexOfFile(store, 'file6.txt');
    final press = tester.getCenter(find.text('file6.txt'));
    final gesture = await holdAt(tester, press);
    await gesture.moveBy(const Offset(0, 136));
    await tester.pump();

    expect(store.selection, pathsBetween(anchor, anchor + 2),
        reason: '滚动 ${offset.toStringAsFixed(1)} px 后，按下点仍然要从锚点行算起');

    await gesture.up();
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget);
    store.dispose();
  });

  testWidgets('贴着下边缘会自动滚动并把后面的行并进选择', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    final rect = tester.getRect(fileListFinder);
    final anchor = indexOfFile(store, 'file1.txt');
    final press = tester.getCenter(find.text('file1.txt'));
    final gesture = await holdAt(tester, press);
    // 手指滑到列表下边缘之外 60 px，落在自动滚动区里。
    await gesture.moveBy(Offset(0, rect.bottom - press.dy + 60));
    await tester.pump();

    final beforePixels = listScroll(tester);
    final beforeCount = store.selection.length;
    expect(beforeCount, greaterThan(1), reason: '刚刚贴边时应该已经从锚点连出一段');

    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final afterPixels = listScroll(tester);

    expect(afterPixels, greaterThan(beforePixels + 20),
        reason: '贴着下边缘应该自动往下滚（现在 ${afterPixels.toStringAsFixed(1)}）');
    expect(store.selection.length, greaterThan(beforeCount),
        reason: '自动滚动后手指下面的行变了，选择要跟着延长');
    expect(store.selection, contains('/file$anchor.txt'),
        reason: '锚点行始终在选择里');
    expect(find.byType(SelectionBar), findsNothing, reason: '拖动期间不显示选择条');
    expect(find.text('位置'), findsNothing,
        reason: '自动滚动期间也不能因为 1 秒计时器弹菜单');

    await gesture.up();
    await tester.pump();
    expect(find.byType(SelectionBar), findsOneWidget);
    expect(store.selection.length, greaterThan(beforeCount));
    store.dispose();
  });

  testWidgets('边缘自动滚动：快速下滑比慢速滚得更多更远', (tester) async {
    // 同一个用例里跑两次：慢速 4 px/帧（250 px/s）与快速 40 px/帧（2500 px/s），
    // 几何、帧数完全相同，只有手指速度不同。
    final slow = await edgeDragScroll(tester, stepPerFrame: 4);
    final fast = await edgeDragScroll(tester, stepPerFrame: 40);

    expect(slow.pixels, greaterThan(20),
        reason: '慢速下滑也贴着边缘滚了 ${slow.pixels.toStringAsFixed(1)} px');
    expect(fast.pixels, greaterThan(slow.pixels * 1.3),
        reason: '同样的帧数，快滑滚了 ${fast.pixels.toStringAsFixed(1)} px，'
            '慢滑只有 ${slow.pixels.toStringAsFixed(1)} px');
    expect(fast.last, greaterThan(slow.last),
        reason: '快滑应该滚到更靠下的行（快 ${fast.last}，慢 ${slow.last}）');
  });

  testWidgets('按住后只横向滑动：不进入框选，1 秒到点仍弹详情菜单', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    final gesture =
        await holdAt(tester, tester.getCenter(find.text('file2.txt')));
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump();
    expect(store.selection, isEmpty, reason: '只有横向位移，不该进入滑动框选');
    expect(find.byType(SelectionBar), findsNothing);
    expect(find.text('位置'), findsNothing, reason: '横向滑不取消 1 秒计时器');

    // 只横向滑不算滑动框选：1 秒到点照样弹菜单，不用等松手。
    await tester.pump(const Duration(milliseconds: 500));
    await pumpDialog(tester);

    expect(find.text('位置'), findsOneWidget, reason: '按住满 1 秒就该弹详情菜单');
    expect(store.selection, isEmpty);

    await gesture.up();
    await tester.pump();
    expect(find.text('位置'), findsOneWidget, reason: '松手不该重复弹菜单');
    store.dispose();
  });
}

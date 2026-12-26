import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: child),
  );
}

void main() {
  final store = AppStore();

  testWidgets('文件行显示名称、大小与时间', (tester) async {
    final f = BngFile.fromJson({
      'name': '报告.pdf',
      'path': '/报告.pdf',
      'isDir': false,
      'size': 2048,
      'mtime': 1700000000,
    });
    await tester.pumpWidget(wrap(Column(children: [
      FileRow(file: f, selected: false, store: store),
    ])));
    expect(find.text('报告.pdf'), findsOneWidget);
    expect(find.textContaining('2.00 KB'), findsOneWidget);
  });

  testWidgets('选中的行显示勾选图标', (tester) async {
    final f = BngFile.fromJson({'name': 'a.txt', 'path': '/a.txt', 'isDir': false});
    await tester.pumpWidget(wrap(Column(children: [
      FileRow(file: f, selected: true, store: store, selectionMode: true),
    ])));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  testWidgets('文件夹瓦片显示文件夹图标', (tester) async {
    final f = BngFile.fromJson({'name': '照片', 'path': '/照片', 'isDir': true});
    await tester.pumpWidget(wrap(SizedBox(
      width: 140,
      height: 140,
      child: FileTile(file: f, selected: false, onTap: () {}, onLongPress: () {}),
    )));
    expect(find.byIcon(Icons.folder_rounded), findsOneWidget);
    expect(find.text('照片'), findsOneWidget);
  });

  testWidgets('分段控件点击会回调', (tester) async {
    var index = 0;
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (context, setState) => BngSegmented(
        labels: const ['全部', '进行中', '已完成'],
        index: index,
        onChanged: (i) => setState(() => index = i),
      ),
    )));
    await tester.tap(find.text('已完成'));
    await tester.pump();
    expect(index, 2);
  });

  testWidgets('空状态显示标题与副标题', (tester) async {
    await tester.pumpWidget(wrap(const BngEmptyState(
      icon: Icons.folder_open_rounded,
      title: '这里还空着',
      subtitle: '上传文件，或新建一个文件夹',
    )));
    expect(find.text('这里还空着'), findsOneWidget);
    expect(find.textContaining('上传文件'), findsOneWidget);
  });

  testWidgets('信息行短值同行，长值换行显示', (tester) async {
    await tester.pumpWidget(wrap(Column(children: const [
      BngInfoRow(label: '大小', value: '1.2 MB'),
    ])));
    final shortLabel = tester.getTopLeft(find.text('大小'));
    final shortValue = tester.getTopLeft(find.text('1.2 MB'));
    expect((shortValue.dy - shortLabel.dy).abs() < 2, isTrue,
        reason: '短值应与标签在同一行');

    await tester.pumpWidget(wrap(SizedBox(
      width: 320,
      child: Column(children: const [
        BngInfoRow(
          label: '位置',
          value: '/非常/非常/非常/非常/非常/非常/非常/非常/非常/非常/长的路径/文件.txt',
        ),
      ]),
    )));
    final longLabel = tester.getTopLeft(find.text('位置'));
    final longValue = tester.getTopLeft(find.textContaining('文件.txt'));
    expect(longValue.dy, greaterThan(longLabel.dy + 4),
        reason: '过长的值应整行换到标签下方');
    expect(find.textContaining('文件.txt'), findsOneWidget);
  });

  testWidgets('提示条显示文字', (tester) async {
    store.toast('已加入上传队列');
    await tester.pumpWidget(wrap(Stack(children: [ToastHost(store: store)])));
    expect(find.text('已加入上传队列'), findsOneWidget);
    store.dismissToasts();
    await tester.pump();
    await tester.pumpWidget(wrap(Stack(children: [ToastHost(store: store)])));
    expect(find.text('已加入上传队列'), findsNothing);
  });
}

void infoRowTests() {}

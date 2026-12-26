import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: Scaffold(body: child));
}

void main() {
  testWidgets('冲突选择框有四个选项', (tester) async {
    String? picked;
    await tester.pumpWidget(wrap(Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          picked = await showConflictDialog(context, const ['a.txt', 'b.txt']);
        },
        child: const Text('open'),
      );
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('目标文件夹已有同名文件'), findsOneWidget);
    expect(find.text('保留两者'), findsOneWidget);
    expect(find.text('替换'), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);
    await tester.tap(find.text('替换'));
    await tester.pumpAndSettle();
    expect(picked, 'replace');
  });

  testWidgets('取消返回 null', (tester) async {
    String? picked;
    await tester.pumpWidget(wrap(Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          picked = await showConflictDialog(context, const ['a.txt']);
        },
        child: const Text('open'),
      );
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(picked, isNull);
  });
}

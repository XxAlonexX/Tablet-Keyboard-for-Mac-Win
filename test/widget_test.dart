// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';

import 'package:pad/main.dart';

void main() {
  testWidgets('Mode toggle switches surfaces', (WidgetTester tester) async {
    await tester.pumpWidget(const PadApp());

    expect(find.text('Space'), findsOneWidget);

    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();

    expect(find.text('Drag to move pointer'), findsOneWidget);
  });
}

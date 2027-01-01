import 'package:flutter_test/flutter_test.dart';
import 'package:bt_chat/main.dart';

void main() {
  testWidgets('BiChat intro opens the name-entry screen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const BichatApp());
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('BiChat'), findsOneWidget);
    expect(find.text('Chat with people nearby'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('Enter your display name'), findsOneWidget);
  });
}

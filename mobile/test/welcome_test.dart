import 'package:flutter_test/flutter_test.dart';
import 'package:my_ai_assistant/main.dart';

void main() {
  testWidgets('welcome screen introduces the app and opens chat', (tester) async {
    await tester.pumpWidget(const MyAssistantApp());
    expect(find.text('Мой AI-помощник'), findsOneWidget);
    expect(find.text('Начать общение'), findsOneWidget);
    await tester.tap(find.text('Начать общение'));
    await tester.pumpAndSettle();
    expect(find.text('Чем могу помочь?'), findsOneWidget);
  });
}

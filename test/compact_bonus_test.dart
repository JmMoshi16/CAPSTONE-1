// A crushed can, bottle or cup pays the compact bonus: where customers see it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ecoreward_bin/core/app_theme.dart';
import 'package:ecoreward_bin/models/models.dart';
import 'package:ecoreward_bin/screens/customer/info_sheets.dart';
import 'package:ecoreward_bin/screens/customer/qr_scanner_screen.dart';

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Widget _app(Widget home) => MaterialApp(theme: AppTheme.light, home: home);

void main() {
  setUpAll(() => SharedPreferences.setMockInitialValues({'notifications_prompted': true}));

  testWidgets('the success screen adds the compact bonus to the scan, and says why', (tester) async {
    await tester.pumpWidget(_app(successScreenPreview(points: 15, basePoints: 10, multiplier: 1.5,
        compactBonus: 5, pointsBefore: 100, lifetimeBefore: 100)));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('+20 points'), findsOneWidget, reason: '15 for the scan + 5 for crushing it');
    expect(find.text('+5 compact bonus · thanks for crushing it'), findsOneWidget);
    expect(find.text('120 pts'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets("a scan's details split the compact bonus from the streak bonus", (tester) async {
    final log = WasteLog(userId: 'u', wasteType: 'Recyclable', pointsEarned: 10, pointsAwarded: 20, compactBonus: 5,
        timestamp: DateTime(2026, 11, 10, 9), binId: 'abcd1234');
    await tester.pumpWidget(_app(Scaffold(body: Builder(builder: (context) =>
        TextButton(onPressed: () => showScanDetailSheet(context, log), child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Compact bonus'), findsOneWidget);
    expect(find.text('+5'), findsNWidgets(2), reason: 'streak bonus 20 - 10 - 5 = +5, and the compact bonus +5');
    expect(find.text('+20 pts'), findsOneWidget);
    await _finish(tester);
  });
}

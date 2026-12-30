import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stage.dart';

/// Walks through the whole app. An overflow or exception on any screen fails the test.
/// SHOTS=folder also saves a picture of every screen.
void main() {
  final shots = Platform.environment['SHOTS'];
  for (final (name, size, text, mode) in const [
    ('dark', Size(360, 760), 1.0, ThemeMode.dark),
    ('light', Size(412, 892), 1.0, ThemeMode.light),
    ('small', Size(320, 568), 1.3, ThemeMode.dark),
  ]) {
    testWidgets('walk through: $name', (tester) async {
      final s = Stage(tester);
      await s.open(size, text: text, mode: mode);
      var n = 0;
      Future<void> shot(String what) async {
        await s.decode();
        if (shots != null) await s.shot('$shots/$name-${n++}-$what.png');
      }

      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pump();
        await tester.tap(f);
        await s.settle();
      }

      await shot('live');
      await tap(find.byTooltip('How it works'));
      await shot('about');
      await tester.tapAt(const Offset(20, 20));
      await s.settle();

      await tester.scrollUntilVisible(find.text('Back door'), 120, scrollable: find.byType(Scrollable).first);
      await tap(find.text('Back door'));
      await s.settle(const Duration(seconds: 3));
      await shot('watch');

      await tap(find.text('New rule'));
      await shot('new');
      await tester.enterText(find.byType(TextField), 'Tell me when my brother comes home');
      await tap(find.text('Check rule'));
      expect(find.text("CamMind doesn't recognise who someone is."), findsOneWidget);
      await shot('refused');
      await tester.enterText(find.byType(TextField), 'Alert me if anyone stays at the back door for 6 seconds');
      await s.settle();
      await tap(find.text('Check rule'));
      expect(find.text('What CamMind understood'), findsOneWidget);
      await shot('understood');
      await tap(find.text('Start watching'));
      for (var i = 0; i < 300 && s.store.alerts.isEmpty; i++) {
        await s.frame(const Duration(milliseconds: 100));
      }
      expect(s.store.alerts, hasLength(1));
      expect(s.detector.notices.single, contains('Back door'));
      await shot('alerted');
      await tap(find.text('View'));
      await shot('evidence');
      await tap(find.text('Correct'));
      expect(s.store.alerts.first.verdict, true);
      await tester.pageBack();
      await s.settle();
      await tester.pageBack();
      await s.settle();

      await tap(find.text('Rules'));
      await shot('rules');
      expect(s.store.rules, hasLength(3));
      await tap(find.text('Alerts'));
      await shot('alerts');
      await tap(find.text('Clear'));
      await tap(find.text('Delete'));
      expect(s.store.alerts, isEmpty);

      // From the Rules tab, starting a rule opens its camera.
      await tap(find.text('Rules'));
      await tap(find.text('New rule'));
      await tester.enterText(find.byType(TextField), 'Alert me if anyone comes in');
      await tap(find.text('Check rule'));
      await tap(find.text('Start watching'));
      expect(find.text('Mark area'), findsOneWidget);
      await tap(find.text('Mark area'));
      expect(s.store.areas, isNotEmpty);
      await shot('area');
      await tap(find.text('Done'));
      await tester.pageBack();
      await s.settle();

      // Find a camera on the Wi-Fi, fail a login, connect, and watch it with a rule.
      await tap(find.text('Live'));
      await tester.scrollUntilVisible(find.text('Find cameras'), -120, scrollable: find.byType(Scrollable).first);
      await tap(find.text('Find cameras'));
      await shot('scanning');
      await s.settle(const Duration(seconds: 4));
      expect(find.text('3 cameras found'), findsOneWidget);
      await shot('found');
      await tap(find.text('Front Door'));
      Finder box(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
      await tester.enterText(box('User name'), 'admin');
      await tester.enterText(box('Password'), 'wrong');
      await tap(find.widgetWithText(FilledButton, 'Connect'));
      await s.settle(const Duration(seconds: 1));
      expect(find.textContaining('did not accept'), findsOneWidget);
      await shot('login');
      await tester.enterText(box('Password'), 'secret');
      await tap(find.widgetWithText(FilledButton, 'Connect'));
      await s.settle(const Duration(seconds: 2));
      expect(s.store.networkCameras.single.host, '192.168.1.64');
      expect(find.text('Rules on this camera'), findsOneWidget);
      await tap(find.text('Mark area'));
      await tap(find.text('Done'));
      await tap(find.text('New rule'));
      await tester.enterText(find.byType(TextField), 'Alert me if anyone stays in the area for 5 seconds');
      await tap(find.text('Check rule'));
      expect(find.text('Marked area'), findsOneWidget);
      await tap(find.text('Start watching'));
      for (var i = 0; i < 400 && s.store.alerts.isEmpty; i++) {
        await s.frame(const Duration(milliseconds: 100));
      }
      expect(s.store.alerts.single.camera, 'Front Door');
      await shot('network-alert');
      await tester.pageBack();
      await s.settle();
      await shot('live-with-camera');
      final rulesBefore = s.store.rules.length;
      await tap(find.byTooltip('Camera options'));
      await tap(find.text('Remove camera and its rules'));
      expect(s.store.networkCameras, isEmpty);
      expect(s.store.rules.length, rulesBefore - 1);
      expect(tester.takeException(), null);
      await s.close();
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:recircle/features/scan/data/image_capture_service.dart';
import 'package:recircle/providers/app_state.dart';
import 'package:recircle/screens/main_navigation_screen.dart';
import 'package:recircle/theme/app_theme.dart';

void main() {
  testWidgets('Home quick actions open their existing workflows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final captureService = _RecordingImageCaptureService();
    final appState = AppState()..sessionReady = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme.copyWith(splashFactory: NoSplash.splashFactory),
        home: MainNavigationScreen(
          appState: appState,
          imageCaptureService: captureService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    expect(find.text('You’re all caught up'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('Book a Pickup'));
    await tester.tap(find.text('Book a Pickup'));
    await tester.pumpAndSettle();
    expect(find.text('Book Recycling Pickup'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('My Pickup Requests'));
    await tester.tap(find.text('My Pickup Requests'));
    await tester.pumpAndSettle();
    expect(find.text('My Pickups'), findsOneWidget);

    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Analyze E-Waste'));
    await tester.tap(find.text('Analyze E-Waste'));
    await tester.pumpAndSettle();
    expect(find.text('Take Photo'), findsOneWidget);
    expect(captureService.sources, isEmpty);
  });
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 12; attempt++) {
    if (finder.hitTestable().evaluate().isNotEmpty) return;
    await tester.drag(
      find.byKey(const ValueKey<String>('customer-dashboard-scroll')),
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsOneWidget);
}

class _RecordingImageCaptureService implements ImageCaptureService {
  final List<ImageSource> sources = [];

  @override
  Future<XFile?> captureOrChoose(ImageSource source) async {
    sources.add(source);
    return null;
  }

  @override
  Future<XFile?> retrieveLostImage() async => null;
}

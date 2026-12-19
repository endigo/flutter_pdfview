import 'package:flutter_pdfview_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('record reader demos', (tester) async {
    Future<void> wait(int ms) => tester.pump(Duration(milliseconds: ms));
    void mark(String s) => debugPrint('CAPMARK $s');
    Future<void> tap(Finder f, int ms) async {
      await tester.tap(f);
      await wait(ms);
    }

    Future<void> show(String title) async {
      await tap(find.text(title), 1200);
    }

    await tester.pumpWidget(const MyApp());
    await wait(1100);
    mark('start');
    await wait(2200);
    await show('Animated reader');
    mark('story');
    await wait(750);
    await tap(find.byTooltip('Play'), 7060);
    await tap(find.byTooltip('Pause'), 350);
    await tap(find.byTooltip('Hide controls'), 800);
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-290, 0),
      const Duration(milliseconds: 450),
    );
    await wait(880);
    await tap(find.byType(PageView), 820);
    mark('endstory');
    await wait(400);
    await tap(find.byTooltip('Back'), 950);
    await show('Custom controls');
    mark('controls');
    await wait(670);
    await tap(find.byTooltip('Bookmark page'), 780);
    final slider = tester.getRect(find.byType(Slider));
    final drag = await tester.startGesture(slider.centerLeft + const Offset(24, 0));
    await wait(220);
    for (int i = 1; i <= 32; i++) {
      await drag.moveTo(slider.centerLeft + Offset(24 + (slider.width - 48) * 0.75 * i / 32, 0));
      await wait(50);
    }
    await wait(480);
    await drag.up();
    await wait(810);
    await tap(find.byTooltip('Zoom in'), 920);
    await tap(find.byTooltip('Zoom out'), 710);
    await tap(find.byTooltip('Choose a page'), 1200);
    await tap(find.byIcon(Icons.bookmark), 1350);
    mark('endcontrols');
    await wait(500);
    await tester.pageBack();
    await wait(950);
    await show('RTL reader');
    mark('rtl');
    await wait(780);
    for (int i = 0; i < 2; i++) {
      await tester.timedDrag(
        find.byType(PageView),
        const Offset(279, 0),
        const Duration(milliseconds: 490),
      );
      await wait(910);
    }
    expect(find.text('3 من 5'), findsOneWidget);
    await tap(find.byTooltip('اختر الصفحة'), 1200);
    await tap(find.text('5'), 1250);
    await tap(find.byTooltip('الصفحة السابقة'), 1170);
    mark('endrtl');
    await wait(1600);
  });
}

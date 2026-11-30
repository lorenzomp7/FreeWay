import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/widgets/screen_reader_announcer.dart';

void main() {
  Future<BuildContext> contextWith(
    WidgetTester tester, {
    required bool supportsAnnounce,
  }) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(supportsAnnounce: supportsAnnounce),
        child: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    return captured;
  }

  testWidgets('sul web e su iOS l\'annuncio parte subito', (tester) async {
    final context = await contextWith(tester, supportsAnnounce: true);
    final live = announceToScreenReader(context, 'Zoom 16 di 19');
    await tester.pump();
    expect(live, isNull);
    expect(
      tester.takeAnnouncements(),
      contains(isAccessibilityAnnouncement('Zoom 16 di 19')),
    );
  });

  testWidgets('su Android il testo va nella regione live', (tester) async {
    final context = await contextWith(tester, supportsAnnounce: false);
    final live = announceToScreenReader(context, 'Zoom 16 di 19');
    await tester.pump();
    expect(live, 'Zoom 16 di 19');
    expect(tester.takeAnnouncements(), isEmpty);

    // Lo stesso messaggio due volte deve cambiare, o TalkBack tace.
    final again = announceToScreenReader(
      context,
      'Zoom 16 di 19',
      previousLive: live,
    );
    expect(again, isNot(live));
    expect(again!.trim(), 'Zoom 16 di 19');
    final third = announceToScreenReader(
      context,
      'Zoom 16 di 19',
      previousLive: again,
    );
    expect(third, isNot(again));
  });

  testWidgets('la regione live espone il messaggio a TalkBack', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: 1,
              height: 1,
              child: ScreenReaderLiveRegion(message: 'Partenza: Via Roma'),
            ),
          ],
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byType(ScreenReaderLiveRegion)),
      containsSemantics(label: 'Partenza: Via Roma', isLiveRegion: true),
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/main.dart';
import 'package:freeway/screens/login_screen.dart';
import 'package:freeway/screens/map_screen.dart';
import 'package:freeway/services/guest_session.dart';
import 'package:freeway/widgets/top_bar.dart';

void main() {
  tearDown(GuestSession.leave);

  test('l\'ospite entra senza account e «Accedi» lo riporta al login', () {
    expect(GuestSession.active.value, isFalse);
    GuestSession.enter();
    expect(GuestSession.active.value, isTrue);
    GuestSession.leave();
    expect(GuestSession.active.value, isFalse);
  });

  test('la mappa si apre con un account o da ospite, se no il login', () {
    expect(gateScreen(signedIn: true, guest: false), isA<MapScreen>());
    expect(gateScreen(signedIn: false, guest: true), isA<MapScreen>());
    expect(gateScreen(signedIn: false, guest: false), isA<LoginScreen>());
  });

  test('il messaggio per l\'ospite dice cosa serve', () {
    expect(kGuestNeedsAccount, contains('account'));
    expect(kGuestNeedsAccount, contains('accedi'));
  });

  testWidgets('l\'ospite vede «Accedi» e non «Esci» né «I tuoi dati»', (
    tester,
  ) async {
    var signIn = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: TopBar(onSignIn: () => signIn++)),
        ),
      ),
    );
    expect(find.byTooltip('Esci'), findsNothing);
    await tester.tap(find.byTooltip('Accedi'));
    expect(signIn, 1);
    await tester.tap(find.byTooltip('Informazioni'));
    await tester.pumpAndSettle();
    expect(find.text('I tuoi dati'), findsNothing);
  });
}

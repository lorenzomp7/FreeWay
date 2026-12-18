import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/place_answer_service.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('id del luogo da osm_type e osm_id', () {
    expect(
      PlaceAnswerService.placeIdOf({
        'osm_type': 'N',
        'osm_id': 123,
        'kind': 'food',
      }),
      'N123',
    );
    expect(PlaceAnswerService.placeIdOf({'name': 'Punto'}), isNull);
    expect(
      PlaceAnswerService.placeIdOf({
        'osm_type': 'R',
        'osm_id': 5,
        'kind': 'city',
      }),
      isNull,
    );
  });

  test('tipo di luogo ammesso dalle regole', () {
    expect(PlaceAnswerService.kindOf({'kind': 'health'}), 'health');
    expect(PlaceAnswerService.kindOf({'kind': 'strano'}), 'poi');
    expect(PlaceAnswerService.kindOf({}), 'poi');
  });

  test('id del documento = luogo_utente', () {
    expect(PlaceAnswerService.docId('W42', 'u1'), 'W42_u1');
  });

  test('payload salva solo Sì e No', () {
    final p = PlaceAnswerService.payload(
      placeId: 'N123',
      kind: 'food',
      position: const LatLng(45.54, 10.22),
      userId: 'u1',
      answers: {'bagno': 'si', 'porta_80': 'non_so', 'wifi': 'si'},
    );
    expect(p, isNotNull);
    expect(p!['answers'], {'bagno': 'si'});
    expect(p['placeId'], 'N123');
    expect(p['kind'], 'food');
    expect(p['lat'], 45.54);
    expect(p['userId'], 'u1');
    expect(p.containsKey('timestamp'), isFalse);
    expect(
      PlaceAnswerService.payload(
        placeId: 'N123',
        kind: 'food',
        position: const LatLng(45.54, 10.22),
        userId: 'u1',
        answers: {'porta_80': 'non_so'},
      ),
      isNull,
    );
  });

  test('parseAnswers scarta valori non validi e non-mappe', () {
    expect(PlaceAnswerService.parseAnswers('x'), isNull);
    expect(PlaceAnswerService.parseAnswers(null), isNull);
    expect(
      PlaceAnswerService.parseAnswers({
        'bagno': 'si',
        'rumore': 'forse',
        'wifi': 'si',
        'porta_80': 3,
      }),
      {'bagno': 'si'},
    );
  });
}

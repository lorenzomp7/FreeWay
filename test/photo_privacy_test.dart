import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeway/services/photo_privacy.dart';
import 'package:image/image.dart' as img;

/// JPEG di prova (disegnato da zero, nessuna foto reale) con l'orientamento
/// Exif [orientation], se dato.
Uint8List makeJpeg(int width, int height, {int? orientation}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(200, 80, 40));
  if (orientation != null) image.exif.imageIfd.orientation = orientation;
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}

void main() {
  group('cleanPhoto', () {
    test('raddrizza secondo l\'orientamento Exif e toglie l\'Exif', () {
      final source = makeJpeg(40, 20, orientation: 6);
      expect(hasExifSegment(source), isTrue);

      final cleaned = cleanPhoto(source);
      expect(cleaned, isNotNull);
      expect(hasExifSegment(cleaned!), isFalse);
      final decoded = img.decodeJpg(cleaned)!;
      // Orientamento 6: la foto va ruotata, quindi larghezza e altezza si
      // scambiano.
      expect(decoded.width, 20);
      expect(decoded.height, 40);
    });

    test('riduce a 1280 px sul lato lungo', () {
      final cleaned = cleanPhoto(makeJpeg(3000, 2000))!;
      final decoded = img.decodeJpg(cleaned)!;
      expect(decoded.width, 1280);
      expect(decoded.height, 853);
    });

    test('riduce anche le foto in piedi', () {
      final decoded = img.decodeJpg(cleanPhoto(makeJpeg(2000, 3000))!)!;
      expect(decoded.height, 1280);
      expect(decoded.width, 853);
    });

    test('una foto piccola resta della stessa misura', () {
      final decoded = img.decodeJpg(cleanPhoto(makeJpeg(300, 200))!)!;
      expect(decoded.width, 300);
      expect(decoded.height, 200);
    });

    test('byte che non sono una foto danno null', () {
      expect(cleanPhoto(Uint8List.fromList([1, 2, 3, 4, 5])), isNull);
      expect(cleanPhoto(Uint8List(0)), isNull);
    });
  });

  group('hasExifSegment', () {
    test('trova il segmento APP1 Exif', () {
      final bytes = Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // Exif
        0xFF, 0xDA, 0x00, 0x02,
      ]);
      expect(hasExifSegment(bytes), isTrue);
    });

    test('un APP1 che non è Exif (per esempio XMP) non conta', () {
      final bytes = Uint8List.fromList([
        0xFF, 0xD8,
        0xFF, 0xE1, 0x00, 0x08, 0x68, 0x74, 0x74, 0x70, 0x3A, 0x2F,
        0xFF, 0xDA, 0x00, 0x02,
      ]);
      expect(hasExifSegment(bytes), isFalse);
    });

    test('trova l\'Exif anche dopo un segmento JFIF (APP0) e byte di riempimento',
        () {
      final bytes = Uint8List.fromList([
        0xFF, 0xD8,
        0xFF, 0xE0, 0x00, 0x04, 0x4A, 0x46, // APP0 (JFIF), lunghezza 4
        0xFF, 0xFF, // byte di riempimento
        0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // Exif
        0xFF, 0xDA, 0x00, 0x02,
      ]);
      expect(hasExifSegment(bytes), isTrue);
    });

    test('non cerca oltre l\'inizio dei dati dell\'immagine', () {
      final bytes = Uint8List.fromList([
        0xFF, 0xD8,
        0xFF, 0xDA, 0x00, 0x02,
        0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00,
      ]);
      expect(hasExifSegment(bytes), isFalse);
    });

    test('byte non JPEG o troncati danno false', () {
      expect(hasExifSegment(Uint8List(0)), isFalse);
      expect(hasExifSegment(Uint8List.fromList([0x89, 0x50, 0x4E])), isFalse);
      expect(hasExifSegment(Uint8List.fromList([0xFF, 0xD8, 0xFF])), isFalse);
      expect(
        hasExifSegment(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0xFF])),
        isFalse,
      );
    });
  });
}

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Lato lungo massimo delle foto delle segnalazioni, in pixel.
const int kPhotoMaxSide = 1280;

/// Qualità JPEG delle foto delle segnalazioni.
const int kPhotoQuality = 80;

/// Foto pronta per l'invio: raddrizzata secondo l'orientamento Exif, ridotta
/// a [kPhotoMaxSide] pixel sul lato lungo (solo se più grande), senza alcun
/// metadato (posizione, modello del telefono, data) e in JPEG di qualità
/// [kPhotoQuality]. `null` se [bytes] non è una foto leggibile.
Uint8List? cleanPhoto(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    var image = img.bakeOrientation(decoded);
    final longSide = image.width > image.height ? image.width : image.height;
    if (longSide > kPhotoMaxSide) {
      image = image.width >= image.height
          ? img.copyResize(
              image,
              width: kPhotoMaxSide,
              interpolation: img.Interpolation.average,
            )
          : img.copyResize(
              image,
              height: kPhotoMaxSide,
              interpolation: img.Interpolation.average,
            );
    }
    image.exif = img.ExifData();
    return Uint8List.fromList(img.encodeJpg(image, quality: kPhotoQuality));
  } catch (_) {
    return null;
  }
}

/// Il JPEG [bytes] contiene ancora un segmento Exif (APP1 che inizia con
/// `Exif\0\0`). Scorre i marcatori dall'inizio fino ai dati dell'immagine.
bool hasExifSegment(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return false;
  const exif = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];
  var i = 2;
  while (i + 3 < bytes.length) {
    if (bytes[i] != 0xFF) return false;
    final marker = bytes[i + 1];
    if (marker == 0xFF) {
      i++; // byte di riempimento
      continue;
    }
    if (marker == 0xDA) return false; // inizio dei dati dell'immagine
    // Marcatori senza lunghezza.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9)) {
      i += 2;
      continue;
    }
    final length = (bytes[i + 2] << 8) | bytes[i + 3];
    if (length < 2) return false;
    if (marker == 0xE1 && i + 4 + exif.length <= bytes.length) {
      var matches = true;
      for (var k = 0; k < exif.length; k++) {
        if (bytes[i + 4 + k] != exif[k]) {
          matches = false;
          break;
        }
      }
      if (matches) return true;
    }
    i += 2 + length;
  }
  return false;
}

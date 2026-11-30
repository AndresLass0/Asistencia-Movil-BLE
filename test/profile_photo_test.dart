import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:proyecto_asistencia/services/profile_photo.dart';

void main() {
  test('la foto se recorta y reduce a 256×256 en JPEG pequeño', () {
    final big = img.Image(width: 1200, height: 800);
    img.fill(big, color: img.ColorRgb8(0, 107, 53));
    final out = ProfilePhoto.shrink(img.encodePng(big))!;
    final back = img.decodeJpg(out)!;
    expect(back.width, ProfilePhoto.size);
    expect(back.height, ProfilePhoto.size);
    // Cabe de sobra en el límite de las reglas (150 000 caracteres).
    expect(base64Encode(out).length, lessThan(150000));
  });

  test('un archivo que no es imagen devuelve null', () {
    expect(ProfilePhoto.shrink(utf8.encode('no soy una imagen')), isNull);
  });

  test('show y clear actualizan la foto compartida', () {
    final jpg = ProfilePhoto.shrink(
      img.encodePng(img.Image(width: 10, height: 10)),
    )!;
    ProfilePhoto.show(base64Encode(jpg));
    expect(ProfilePhoto.current.value, isNotNull);
    ProfilePhoto.clear();
    expect(ProfilePhoto.current.value, isNull);
  });
}

import 'dart:convert';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Foto de perfil del usuario con sesión.
///
/// Se guarda en `users/{uid}.photo` como JPEG pequeño en base64 (Cloud
/// Storage exige el plan Blaze). [current] la comparte con `UserAvatar` en
/// toda la app; la fijan `HomeScreen` y `TeacherHomeScreen` al leer el
/// perfil y la limpian al cerrar sesión.
class ProfilePhoto {
  ProfilePhoto._();

  /// Lado de la foto guardada, en píxeles.
  static const size = 256;

  /// Foto actual (bytes JPEG) o null si no hay.
  static final current = ValueNotifier<Uint8List?>(null);

  static String _shown = '';

  /// Muestra la foto [base64] del perfil ('' = sin foto).
  static void show(String base64) {
    if (base64 == _shown) return;
    _shown = base64;
    try {
      current.value = base64.isEmpty ? null : base64Decode(base64);
    } catch (_) {
      current.value = null;
    }
  }

  static void clear() => show('');

  /// Elige una imagen y la reduce a [size]×[size] (recorte cuadrado, JPEG).
  /// Devuelve el base64 listo para guardar, o null si se canceló.
  /// Lanza [FormatException] si el archivo no es una imagen válida.
  static Future<String?> pick() async {
    final file = await FilePicker.pickFile(type: FileType.image);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    // Decodificar una foto de la cámara tarda: fuera del hilo de la UI.
    final jpg = await Isolate.run(() => shrink(bytes));
    if (jpg == null) {
      throw const FormatException('El archivo no es una imagen válida.');
    }
    return base64Encode(jpg);
  }

  /// Recorta al centro, reduce a [size] px y codifica en JPEG. Null si
  /// [bytes] no es una imagen.
  static Uint8List? shrink(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final oriented = img.bakeOrientation(decoded);
    final square = img.copyResizeCropSquare(oriented, size: size);
    return img.encodeJpg(square, quality: 80);
  }
}

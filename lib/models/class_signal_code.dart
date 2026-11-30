import 'dart:math';

/// Formato de la **señal de la clase** que emite por Bluetooth (BLE) el
/// celular del docente mientras la sesión está abierta.
///
/// La señal es un UUID de servicio de 128 bits con tres partes:
///
/// ```
/// b1a5a515-7e00-TTTT-KKKK-KKKKKKKKKKKK
/// └─ prefijo ─┘ └tag┘ └──── código ───┘
/// ```
///
/// - **Prefijo** fijo: identifica las señales de BioAsistencia.
/// - **Etiqueta** (4 hex): se deriva del id de la sesión. Sirve para que el
///   estudiante ignore la señal de otra clase cercana; no es secreta.
/// - **Código** (16 hex = 64 bits): aleatorio, cambia cada
///   [rotation]. El docente lo guarda en `sessionBeacons/{sessionId}`
///   (solo él lo puede leer) y las reglas de Firestore solo aceptan una
///   asistencia con el código vigente o el anterior.
///
/// Todo cabe en un solo UUID para que funcione igual en Android y en iOS
/// (iOS solo deja anunciar UUID de servicio, no datos del fabricante).
class ClassSignalCode {
  ClassSignalCode._();

  static const prefix = 'b1a5a5157e00';

  /// Cada cuánto cambia el código.
  static const rotation = Duration(seconds: 30);

  static final _token = RegExp(r'^[0-9a-f]{16}$');

  /// Etiqueta de 4 hex de la sesión (FNV-1a de 32 bits, 16 bits bajos).
  static String tagFor(String sessionId) {
    var hash = 0x811c9dc5;
    for (final unit in sessionId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return (hash & 0xffff).toRadixString(16).padLeft(4, '0');
  }

  /// Código nuevo de 16 hex.
  static String newToken([Random? random]) {
    final r = random ?? Random.secure();
    return [
      for (var i = 0; i < 8; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static bool isToken(String value) => _token.hasMatch(value);

  /// UUID que se anuncia para [sessionId] con [token].
  static String uuidFor(String sessionId, String token) {
    assert(isToken(token));
    final hex = '$prefix${tagFor(sessionId)}$token';
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  /// Etiqueta de sesión de [uuid] si es una señal de BioAsistencia (de
  /// cualquier sesión); si no, null. Para el diagnóstico.
  static String? tagFrom(String uuid) {
    final hex = uuid.replaceAll('-', '').trim().toLowerCase();
    if (hex.length != 32 || !hex.startsWith(prefix)) return null;
    return hex.substring(12, 16);
  }

  /// Código contenido en [uuid] si es la señal de [sessionId]; si no, null.
  /// Acepta mayúsculas y UUID con o sin guiones.
  static String? tokenFrom(String uuid, String sessionId) {
    final hex = uuid.replaceAll('-', '').trim().toLowerCase();
    if (hex.length != 32 || !hex.startsWith(prefix)) return null;
    if (hex.substring(12, 16) != tagFor(sessionId)) return null;
    final token = hex.substring(16);
    return isToken(token) ? token : null;
  }
}

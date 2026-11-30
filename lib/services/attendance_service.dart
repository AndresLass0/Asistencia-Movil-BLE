import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/attendance_record.dart';
import '../models/course.dart';
import '../models/course_session.dart';
import 'class_signal.dart';
import 'device_key.dart';

/// Qué eligió el usuario al cerrar una pantalla de resultado.
enum AttendanceAction { home, retry, history }

/// Por qué no se pudo registrar la asistencia.
enum AttendanceFailure {
  /// El docente no tiene una sesión abierta para la asignatura.
  noOpenSession,

  /// Sin conexión con el servidor.
  offline,

  /// Las reglas rechazaron la operación (no matriculado, sesión cerrada…).
  denied,

  /// Este celular ya registró a otro estudiante en la sesión.
  deviceInUse,

  /// No se captó la señal de la clase (lejos del docente o no emite).
  noClassSignal,

  /// El Bluetooth dio un error al buscar la señal.
  signalError,

  /// El escaneo no vio ningún dispositivo (sistema bloqueándolo, p. ej.
  /// Ubicación apagada en Android).
  scanBlocked,

  /// El Bluetooth está apagado.
  bluetoothOff,

  /// No se concedió el permiso de Bluetooth.
  bluetoothDenied,

  /// No se puede identificar el celular (web o escritorio).
  unsupportedDevice,

  /// Otro error.
  unknown,
}

/// Resultado de un intento de registro.
class AttendanceResult {
  const AttendanceResult.success(
    this.record,
    this.session, {
    this.alreadyRegistered = false,
  }) : failure = null,
       detail = null;
  const AttendanceResult.failure(this.failure, {this.session, this.detail})
    : record = null,
      alreadyRegistered = false;

  /// Detalle técnico del fallo (paso y causa), para diagnosticar.
  final String? detail;

  final AttendanceRecord? record;
  final CourseSession? session;
  final AttendanceFailure? failure;

  /// La asistencia ya existía para esa sesión (no se duplicó).
  final bool alreadyRegistered;

  bool get isSuccess => record != null;
}

/// Registro de asistencia contra Cloud Firestore.
///
/// Solo se puede registrar asistencia mientras `sessions/{id}.status ==
/// 'open'`, con la matrícula activa, con el código de la **señal de la
/// clase** que emite por Bluetooth el celular del docente (vigente o
/// anterior) y desde un celular que no haya registrado a otro estudiante en
/// la misma sesión. Todo lo exigen también las reglas de Firestore.
class AttendanceService {
  AttendanceService._();

  static FirebaseFirestore get _db => FirebaseFirestore.instance;
  static const _timeout = Duration(seconds: 15);

  /// Busca en el servidor (no en caché) la sesión abierta más reciente de
  /// la asignatura y registra la asistencia del estudiante.
  static Future<AttendanceResult> registerForCourse({
    required String uid,
    required String email,
    required Course course,
    ClassSignalRadio radio = const BleClassSignalRadio(),
  }) async {
    final deviceKey = await DeviceKey.get();
    if (deviceKey == null) {
      return const AttendanceResult.failure(
        AttendanceFailure.unsupportedDevice,
      );
    }
    final me = email.trim().toLowerCase();
    // Paso en curso, para explicar en qué parte falló.
    var step = 'buscar la sesión abierta';
    CourseSession? found;
    try {
      final snap = await _db
          .collection('sessions')
          .where('courseId', isEqualTo: course.id)
          .where('status', isEqualTo: 'open')
          .get(const GetOptions(source: Source.server))
          .timeout(_timeout);
      // Solo cuentan las sesiones dentro de su ventana de registro.
      final sessions =
          [for (final d in snap.docs) CourseSession.fromMap(d.id, d.data())]
              .where((s) => s.isOpen)
              .toList()
            ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
      if (sessions.isEmpty) {
        final now = DateTime.now();
        final ends = [
          for (final d in snap.docs)
            CourseSession.fromMap(d.id, d.data()).endsAt,
        ].whereType<DateTime>().toList();
        return AttendanceResult.failure(
          AttendanceFailure.noOpenSession,
          detail:
              'Sesiones abiertas en el servidor para esta asignatura: '
              '${snap.docs.length}. Hora de este celular: ${_hm(now)}'
              '${ends.isEmpty ? '' : '; el registro cerraba a las ${ends.map(_hm).join(', ')}'}.',
        );
      }
      final session = sessions.first;
      found = session;
      step = 'comprobar si ya estabas registrado';

      final ref = _db
          .collection('attendance')
          .doc(AttendanceRecord.docId(session.id, me));
      // Consulta (no lectura directa): si el documento aún no existe, las
      // reglas no pueden comprobar su correo y Firestore niega el `get`
      // (permission-denied). Filtrando por el propio correo sí se permite.
      final existing = await _db
          .collection('attendance')
          .where('email', isEqualTo: me)
          .where('sessionId', isEqualTo: session.id)
          .limit(1)
          .get(const GetOptions(source: Source.server))
          .timeout(_timeout);
      if (existing.docs.isNotEmpty) {
        final doc = existing.docs.first;
        return AttendanceResult.success(
          AttendanceRecord.fromMap(doc.id, doc.data()),
          session,
          alreadyRegistered: true,
        );
      }

      // Señal de la clase: sin el código que emite el celular del docente
      // no hay registro (las reglas lo rechazarían).
      step = 'buscar la señal de la clase';
      final signal = await findClassSignal(radio, session.id);
      final token = signal.token;
      if (token == null) {
        return AttendanceResult.failure(switch (signal.problem!) {
          SignalProblem.bluetoothOff => AttendanceFailure.bluetoothOff,
          SignalProblem.permissionDenied => AttendanceFailure.bluetoothDenied,
          SignalProblem.unsupported => AttendanceFailure.unsupportedDevice,
          SignalProblem.scanBlocked => AttendanceFailure.scanBlocked,
          SignalProblem.failed => AttendanceFailure.signalError,
          SignalProblem.notFound => AttendanceFailure.noClassSignal,
        }, session: session);
      }

      // Un celular, un estudiante por sesión: el documento solo se puede
      // crear una vez (las reglas no permiten sobrescribirlo).
      step = 'comprobar el celular';
      final device = _db
          .collection('sessionDevices')
          .doc('${session.id}_$deviceKey');
      final used = await device
          .get(const GetOptions(source: Source.server))
          .timeout(_timeout);
      if (used.exists && used.data()?['email'] != me) {
        return const AttendanceResult.failure(AttendanceFailure.deviceInUse);
      }

      final batch = _db.batch()
        ..set(ref, {
          'email': me,
          'studentUid': uid,
          'courseId': course.id,
          'sessionId': session.id,
          'teacherUid': course.teacherUid,
          'method': AttendanceMethod.session.id,
          'deviceKey': deviceKey,
          'beaconToken': token,
          'registeredAt': FieldValue.serverTimestamp(),
        });
      if (!used.exists) {
        batch.set(device, {
          'email': me,
          'sessionId': session.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      step = 'guardar la asistencia (reglas del servidor)';
      await batch.commit().timeout(_timeout);
      final saved = await ref
          .get(const GetOptions(source: Source.server))
          .timeout(_timeout);
      return AttendanceResult.success(
        AttendanceRecord.fromMap(saved.id, saved.data()!),
        session,
      );
    } on TimeoutException {
      return AttendanceResult.failure(
        AttendanceFailure.offline,
        session: found,
        detail: 'Sin respuesta del servidor al $step.',
      );
    } on FirebaseException catch (e) {
      return AttendanceResult.failure(
        switch (e.code) {
          'unavailable' => AttendanceFailure.offline,
          'permission-denied' => AttendanceFailure.denied,
          _ => AttendanceFailure.unknown,
        },
        session: found,
        detail:
            'Falló al $step: ${e.code}'
            '${found == null ? '' : '. Sesión ${found.id}, cierra a las ${found.endsAt == null ? '—' : _hm(found.endsAt!)}; hora de este celular ${_hm(DateTime.now())}'}.',
      );
    } catch (e) {
      return AttendanceResult.failure(
        AttendanceFailure.unknown,
        session: found,
        detail: 'Falló al $step: $e',
      );
    }
  }

  static String _hm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'
      ':${d.second.toString().padLeft(2, '0')}';

  /// Guarda un reporte de incidencia para el docente (`incidents`).
  static Future<void> reportIncident({
    required String uid,
    required String email,
    required String courseId,
    required String message,
    String? sessionId,
    String teacherUid = '',
  }) => _db
      .collection('incidents')
      .add({
        'studentUid': uid,
        'email': email.trim().toLowerCase(),
        'courseId': courseId,
        'sessionId': ?sessionId,
        'teacherUid': teacherUid,
        'message': message.trim(),
        'createdAt': FieldValue.serverTimestamp(),
      })
      .timeout(_timeout);
}

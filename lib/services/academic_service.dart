import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/academic_snapshot.dart';
import '../models/attendance_record.dart';
import '../models/course.dart';
import '../models/course_session.dart';
import '../models/enrollment.dart';
import '../models/justification.dart';

/// Lectura en tiempo real de los datos académicos del estudiante.
///
/// Colecciones (ver `docs/MODELO_DE_DATOS.md` y `firestore.rules`):
/// - `enrollments`: sus matrículas (`email == su correo`).
/// - `courses`    : cada asignatura de una matrícula visible (por id).
/// - `sessions`   : sesiones de esas asignaturas.
/// - `attendance` : sus asistencias (`email == su correo`).
/// - `justifications`: inasistencias que el docente justificó (por correo).
class AcademicService {
  AcademicService._();

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Nombre y código del perfil del estudiante (`users/{uid}`), o null.
  static Future<({String name, String code})?> _myProfile() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    try {
      final d = await _db.collection('users').doc(uid).get();
      final name = (d.data()?['name'] as String? ?? '').trim();
      final code = d.data()?['code'] as String? ?? '';
      if (name.isEmpty || code.isEmpty) return null;
      return (name: name, code: code);
    } catch (_) {
      return null;
    }
  }

  /// Si lo invitaron a mano, nombre y código salen de su perfil (el docente
  /// pudo escribirlos mal). La lista importada es oficial: no se toca. Las
  /// reglas solo aceptan los valores de su propio `users/{uid}`.
  static Map<String, Object> _profileFix(
    Enrollment e,
    ({String name, String code})? p,
  ) {
    if (p == null || e.source != EnrollmentSource.manual) return const {};
    if (e.name == p.name && e.code == p.code) return const {};
    return {'name': p.name, 'code': p.code};
  }

  /// Firestore admite como máximo 30 valores en un filtro `whereIn`.
  static const _whereInLimit = 30;

  /// Emite un [AcademicSnapshot] cada vez que cambia cualquiera de las
  /// fuentes. Los errores (p. ej. reglas sin publicar) se propagan.
  static Stream<AcademicSnapshot> watch(String email) {
    final me = email.trim().toLowerCase();
    late StreamController<AcademicSnapshot> controller;
    StreamSubscription? enrollmentsSub, attendanceSub, justificationsSub;
    final courseSubs = <String, StreamSubscription>{};
    final sessionSubs = <StreamSubscription>[];

    List<Enrollment>? enrollments;
    List<AttendanceRecord>? attendance;
    List<Justification>? justifications;
    final courses = <String, Course?>{}; // null = aún sin leer o eliminada
    final loaded = <String>{};
    var sessionChunks = <int, List<CourseSession>>{};
    var expectedChunks = 0;
    var sessionIds = <String>[];
    var fromCache = false;
    // Matrículas ya marcadas como recibidas en esta suscripción (id + hora
    // de la invitación), para no repetir la escritura.
    final marked = <String>{};
    Future<({String name, String code})?>? profile;

    /// Avisa al docente de que la invitación o la matrícula llegó a la app
    /// del estudiante (`studentSeenAt`) y, si lo invitaron a mano, corrige
    /// nombre y código con los de su perfil. Solo con datos del servidor.
    Future<void> markDelivered(QuerySnapshot<Map<String, dynamic>> snap) async {
      if (snap.metadata.isFromCache || snap.metadata.hasPendingWrites) return;
      final list = [
        for (final e in enrollments ?? const <Enrollment>[])
          if (e.status == EnrollmentStatus.invited || e.isActive) e,
      ];
      if (list.isEmpty) return;
      final p = await (profile ??= _myProfile());
      for (final e in list) {
        final update = <String, Object>{
          ..._profileFix(e, p),
          if (!e.delivered) 'studentSeenAt': FieldValue.serverTimestamp(),
        };
        if (update.isEmpty) continue;
        final key =
            '${e.id}@${e.statusAt?.millisecondsSinceEpoch}@${e.name}@${e.code}';
        if (!marked.add(key)) continue;
        // Si falla (p. ej. reglas sin publicar), no interrumpe nada.
        _db.collection('enrollments').doc(e.id).update(update).catchError((
          Object _,
        ) {
          marked.remove(key);
        });
      }
    }

    void emit() {
      if (enrollments == null || attendance == null) return;
      if (justifications == null) return;
      if (loaded.length < courseSubs.length) return;
      if (sessionChunks.length < expectedChunks) return;
      controller.add(
        AcademicSnapshot(
          courses: courses.values.whereType<Course>().toList(),
          sessions: [for (final c in sessionChunks.values) ...c],
          attendance: attendance!,
          enrollments: enrollments!,
          justifications: justifications!,
          isFromCache: fromCache,
        ),
      );
    }

    void watchSessions(List<String> ids) {
      for (final s in sessionSubs) {
        s.cancel();
      }
      sessionSubs.clear();
      sessionChunks = {};
      sessionIds = ids;
      expectedChunks = (ids.length / _whereInLimit).ceil();
      for (var i = 0; i < expectedChunks; i++) {
        final chunk = ids.skip(i * _whereInLimit).take(_whereInLimit).toList();
        sessionSubs.add(
          _db
              .collection('sessions')
              .where('courseId', whereIn: chunk)
              .snapshots()
              .listen((snap) {
                sessionChunks[i] = [
                  for (final d in snap.docs)
                    CourseSession.fromMap(d.id, d.data()),
                ];
                emit();
              }, onError: controller.addError),
        );
      }
    }

    void sync(List<Enrollment> list) {
      final visible = {
        for (final e in list)
          if (e.status.studentCanSee) e.courseId,
      };
      for (final id in courseSubs.keys.toList()) {
        if (visible.contains(id)) continue;
        courseSubs.remove(id)?.cancel();
        courses.remove(id);
        loaded.remove(id);
      }
      for (final id in visible) {
        if (courseSubs.containsKey(id)) continue;
        courseSubs[id] = _db.collection('courses').doc(id).snapshots().listen((
          doc,
        ) {
          final data = doc.data();
          courses[id] = data == null ? null : Course.fromMap(doc.id, data);
          loaded.add(id);
          emit();
        }, onError: controller.addError);
      }
      // Las invitaciones no necesitan sesiones.
      final withSessions = [
        for (final e in list)
          if (e.status.studentCanSee && e.status != EnrollmentStatus.invited)
            e.courseId,
      ]..sort();
      if (withSessions.join(',') != sessionIds.join(',')) {
        watchSessions(withSessions);
      }
    }

    controller = StreamController<AcademicSnapshot>(
      onListen: () {
        enrollmentsSub = _db
            .collection('enrollments')
            .where('email', isEqualTo: me)
            .snapshots(includeMetadataChanges: true)
            .listen((snap) {
              fromCache = snap.metadata.isFromCache;
              enrollments = [
                for (final d in snap.docs) Enrollment.tryParse(d.data()),
              ].whereType<Enrollment>().toList();
              sync(enrollments!);
              emit();
              markDelivered(snap);
            }, onError: controller.addError);

        attendanceSub = _db
            .collection('attendance')
            .where('email', isEqualTo: me)
            .snapshots()
            .listen((snap) {
              attendance = [
                for (final d in snap.docs)
                  AttendanceRecord.fromMap(d.id, d.data()),
              ];
              emit();
            }, onError: controller.addError);

        // Si el docente justifica una falta, baja en tiempo real.
        justificationsSub = _db
            .collection('justifications')
            .where('email', isEqualTo: me)
            .snapshots()
            .listen(
              (snap) {
                justifications = [
                  for (final d in snap.docs) Justification.tryParse(d.data()),
                ].whereType<Justification>().toList();
                emit();
              },
              // Sin permiso (reglas sin publicar): se sigue sin justificaciones.
              onError: (Object _) {
                justifications = const [];
                emit();
              },
            );
      },
      onCancel: () async {
        await enrollmentsSub?.cancel();
        await attendanceSub?.cancel();
        await justificationsSub?.cancel();
        for (final s in courseSubs.values) {
          await s.cancel();
        }
        for (final s in sessionSubs) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }

  /// El estudiante acepta o rechaza una invitación, o cancela la
  /// asignatura. Las reglas solo permiten esas transiciones sobre su propia
  /// matrícula.
  static Future<void> setMyStatus(
    Enrollment enrollment,
    EnrollmentStatus status,
  ) async => _db
      .collection('enrollments')
      .doc(enrollment.id)
      .update({
        // Al aceptar queda con su nombre y código reales (si lo invitaron a
        // mano con datos mal escritos).
        if (status == EnrollmentStatus.active)
          ..._profileFix(enrollment, await _myProfile()),
        'status': status.id,
        'statusAt': FieldValue.serverTimestamp(),
        'teacherSeen': false,
        // Si responde, la invitación le llegó: el docente lo ve inscrito
        // aunque la marca aparte (markDelivered) no se haya podido guardar.
        if (!enrollment.delivered)
          'studentSeenAt': FieldValue.serverTimestamp(),
      })
      .timeout(const Duration(seconds: 15));
}

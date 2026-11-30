import 'package:cloud_firestore/cloud_firestore.dart';

/// Revisión del docente sobre una inasistencia.
enum AbsenceStatus {
  /// Inasistencia justificada por el docente.
  justified('justified', 'Inasistencia justificada'),

  /// Falta confirmada por el docente.
  confirmed('confirmed', 'Falta confirmada');

  const AbsenceStatus(this.id, this.label);
  final String id;
  final String label;

  static AbsenceStatus? fromId(Object? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return null;
  }
}

/// Revisión de una inasistencia (`justifications/{sessionId}_{correo}`).
///
/// Una inasistencia **justificada** no cuenta como falta ni en el porcentaje
/// (decisión del usuario, 2026-11-29): el estudiante la ve bajar en tiempo
/// real y el margen de faltas permitidas se recalcula. "Falta confirmada"
/// sigue contando como falta.
class Justification {
  const Justification({
    required this.sessionId,
    required this.courseId,
    required this.email,
    required this.status,
    this.teacherUid = '',
    this.updatedAt,
  });

  final String sessionId;
  final String courseId;

  /// Correo institucional del estudiante (minúsculas).
  final String email;
  final AbsenceStatus status;
  final String teacherUid;
  final DateTime? updatedAt;

  static String docId(String sessionId, String email) =>
      '${sessionId}_${email.trim().toLowerCase()}';

  String get id => docId(sessionId, email);

  static Justification? tryParse(Map<String, dynamic> map) {
    final status = AbsenceStatus.fromId(map['status']);
    if (status == null) return null;
    final ts = map['updatedAt'];
    return Justification(
      sessionId: map['sessionId'] as String? ?? '',
      courseId: map['courseId'] as String? ?? '',
      email: (map['email'] as String? ?? '').toLowerCase(),
      status: status,
      teacherUid: map['teacherUid'] as String? ?? '',
      updatedAt: ts is Timestamp ? ts.toDate() : null,
    );
  }
}

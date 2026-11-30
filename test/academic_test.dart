import 'package:flutter_test/flutter_test.dart';
import 'package:proyecto_asistencia/models/academic_snapshot.dart';
import 'package:proyecto_asistencia/models/course.dart';
import 'package:proyecto_asistencia/models/course_session.dart';
import 'package:proyecto_asistencia/models/enrollment.dart';
import 'package:proyecto_asistencia/models/justification.dart';
import 'package:proyecto_asistencia/services/report_service.dart';

import 'fixtures.dart';

void main() {
  // Necesario para leer los recursos (fuentes del PDF) con rootBundle.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Course / ClassSchedule', () {
    test('parsea horario válido y descarta inválidos', () {
      expect(
        ClassSchedule.tryParse({'day': 1, 'start': '18:00', 'end': '20:00'}),
        isNotNull,
      );
      expect(
        ClassSchedule.tryParse({'day': 8, 'start': '18:00', 'end': '20:00'}),
        isNull,
      );
      expect(
        ClassSchedule.tryParse({'day': 1, 'start': '20:00', 'end': '18:00'}),
        isNull,
      );
      expect(
        ClassSchedule.tryParse({'day': 1, 'start': '25:00', 'end': '26:00'}),
        isNull,
      );
      expect(ClassSchedule.tryParse('texto'), isNull);
    });

    test('scheduleLabel agrupa días con el mismo horario', () {
      expect(programming.scheduleLabel, 'Lun y Mié · 6:00 PM — 8:00 PM');
      expect(calculus.scheduleLabel, 'Horario no registrado');
    });

    test('fromMap tolera campos ausentes', () {
      final c = Course.fromMap('x', {});
      expect(c.name, 'Asignatura sin nombre');
      expect(c.location, '');
      expect(c.maxAbsences, isNull);
    });

    test('location omite partes vacías', () {
      expect(programming.location, 'Aula 302 • Edificio A');
    });
  });

  group('AcademicSnapshot', () {
    final data = sampleSnapshot();

    test('periodos ordenados y periodo actual', () {
      expect(data.periods, ['2026-2', '2026-1']);
      expect(data.currentPeriod, '2026-2');
      expect(data.currentCourses.map((c) => c.id), ['c2', 'c1', 'c3']);
    });

    test('estadísticas por asignatura', () {
      final s = data.statsFor(programming);
      expect(s.attended, 1);
      expect(s.absences, 1);
      expect(s.held, 2);
      expect(s.percent, 50);
      expect(s.canRegister, isTrue);
      expect(data.statsFor(networks).percent, isNull);
    });

    test('una sesión abierta sin registro no cuenta como falta', () {
      expect(data.statsFor(programming).absences, 1);
    });

    test('resúmenes', () {
      expect(data.overall.attended, 3);
      expect(data.overall.absences, 1);
      expect(data.overall.percent, 75);
      final current = data.summaryFor(data.currentCourses);
      expect(current.held, 3);
      expect(current.percent, 67);
    });

    test('clases de hoy con su estado', () {
      final today = data.todayClasses(testNow);
      expect(today.map((t) => t.course.id), ['c2', 'c1']);
      expect(today[0].status, ClassTimeStatus.finished);
      expect(today[1].status, ClassTimeStatus.inProgress);
    });

    test('siguiente clase', () {
      final next = data.nextClass(testNow)!;
      expect(next.course.id, 'c1');
      expect(next.startsAt, DateTime(2026, 11, 4, 18));
    });

    test('sesiones pendientes y asignatura sugerida', () {
      expect(data.pendingOpenCourses.map((c) => c.id), ['c1']);
      expect(data.suggestedAttendanceCourse(testNow)?.id, 'c1');
    });

    test('sin sesión abierta sugiere la clase en horario', () {
      final d = sampleSnapshot(courses: [databases, networks]);
      final at = DateTime(2026, 11, 2, 15);
      expect(d.suggestedAttendanceCourse(at)?.id, 'c2');
      expect(d.suggestedAttendanceCourse(DateTime(2026, 11, 3, 15)), isNull);
    });

    test('registrar la sesión abierta la quita de pendientes', () {
      final d = AcademicSnapshot(
        courses: data.courses,
        sessions: data.sessions,
        attendance: [
          ...data.attendance,
          record('s3', 'c1', DateTime(2026, 11, 2, 18, 4)),
        ],
      );
      expect(d.pendingOpenCourses, isEmpty);
      expect(d.statsFor(programming).openSessionRecord, isNotNull);
      expect(d.statsFor(programming).attended, 2);
    });
  });

  test('PDF del historial se genera con datos reales', () async {
    final bytes = await ReportService.buildHistoryPdf(
      studentName: 'Ana Pérez',
      email: 'ana@udla.edu.co',
      code: '1020304050',
      data: sampleSnapshot(),
      generatedAt: testNow,
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(bytes.length, greaterThan(1000));
  });

  group('AcademicSnapshot con matrículas', () {
    Enrollment enroll(
      Course c,
      EnrollmentStatus status, {
      DateTime? statusAt,
    }) => Enrollment(
      courseId: c.id,
      email: email,
      code: '12345',
      name: 'Ana',
      status: status,
      statusAt: statusAt ?? DateTime(2026, 1, 1),
      studentSeenAt: DateTime(2000),
    );

    final a = course(id: 'a', name: 'A');
    final b = course(id: 'b', name: 'B');
    final c = course(id: 'c', name: 'C');
    final d = course(id: 'd', name: 'D');
    final s1 = session('s1', 'b', DateTime(2026, 10, 19, 18));
    final s2 = session('s2', 'b', DateTime(2026, 10, 26, 18));

    AcademicSnapshot snap() => AcademicSnapshot(
      courses: [a, b, c, d],
      sessions: [s1, s2],
      attendance: const [],
      enrollments: [
        enroll(a, EnrollmentStatus.active),
        // Canceló entre s1 y s2.
        enroll(b, EnrollmentStatus.withdrawn, statusAt: DateTime(2026, 10, 22)),
        enroll(c, EnrollmentStatus.invited),
        enroll(d, EnrollmentStatus.declined),
      ],
    );

    test('faltas: estadísticas, resumen global y detalle coinciden', () {
      final m = course(id: 'm', name: 'M', maxAbsences: 2);
      final ss = [
        for (var i = 0; i < 4; i++)
          CourseSession(
            id: 'm$i',
            courseId: 'm',
            isOpen: false,
            startsAt: DateTime(2026, 10, 5 + i * 7, 18),
            endsAt: DateTime(2026, 10, 5 + i * 7, 18, 15),
          ),
      ];
      // Se inscribió después de la primera sesión.
      final data = AcademicSnapshot(
        courses: [m],
        sessions: ss,
        attendance: const [],
        enrollments: [
          enroll(m, EnrollmentStatus.active, statusAt: DateTime(2026, 10, 8)),
        ],
      );
      expect(data.expectedAt(ss[0]), isFalse); // detalle: "No inscrito"
      expect(data.expectedAt(ss[1]), isTrue); // detalle: "Ausente"
      expect(data.statsFor(m).absences, 3);
      expect(data.overall.absences, 3);
      // 3 faltas de 2 permitidas: perdió por fallas.
      expect(m.absenceLevel(3), AbsenceLevel.lost);
      expect(m.absenceLevel(2), AbsenceLevel.warning); // sin faltas libres
      expect(m.absenceLevel(1), AbsenceLevel.warning); // le queda 1
      expect(m.absenceLevel(0), AbsenceLevel.ok);
      expect(course(id: 'x', name: 'X').absenceLevel(9), AbsenceLevel.ok);
    });

    test('una falta justificada deja de contar y baja el nivel', () {
      final m = course(id: 'm', name: 'M', maxAbsences: 2);
      final ss = [
        for (var i = 0; i < 3; i++)
          CourseSession(
            id: 'j$i',
            courseId: 'm',
            isOpen: false,
            startsAt: DateTime(2026, 10, 5 + i * 7, 18),
            endsAt: DateTime(2026, 10, 5 + i * 7, 18, 15),
          ),
      ];
      AcademicSnapshot build(List<Justification> js) => AcademicSnapshot(
        courses: [m],
        sessions: ss,
        attendance: const [],
        enrollments: [enroll(m, EnrollmentStatus.active)],
        justifications: js,
      );
      final before = build(const []);
      expect(before.statsFor(m).absences, 3);
      expect(m.absenceLevel(3), AbsenceLevel.lost);
      final after = build([
        Justification(
          sessionId: 'j0',
          courseId: 'm',
          email: email,
          status: AbsenceStatus.justified,
        ),
      ]);
      expect(after.statsFor(m).absences, 2);
      expect(after.statsFor(m).justified, 1);
      expect(after.overall.absences, 2);
      expect(m.absenceLevel(2), AbsenceLevel.warning); // ya no pierde
      expect(after.isJustified('j0'), isTrue);
    });

    test('si el docente lo quita de la lista, no la ve', () {
      expect(EnrollmentStatus.removed.studentCanSee, isFalse);
      expect(EnrollmentStatus.withdrawn.studentCanSee, isTrue);
    });

    test('invitaciones aparte; rechazadas ocultas', () {
      final data = snap();
      expect(data.invitations.single.course.id, 'c');
      expect(data.courses.map((x) => x.id), ['a', 'b']);
      expect(data.currentCourses.map((x) => x.id), ['a']);
    });

    test('tras cancelar solo cuentan las faltas anteriores', () {
      final data = snap();
      final stats = data.statsFor(b);
      expect(stats.absences, 1); // s1 sí, s2 ya había cancelado
      expect(stats.canRegister, isFalse);
    });
  });
}

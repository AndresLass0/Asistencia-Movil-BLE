import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proyecto_asistencia/models/enrollment.dart';
import 'package:proyecto_asistencia/models/incident.dart';
import 'package:proyecto_asistencia/models/teacher_snapshot.dart';
import 'package:proyecto_asistencia/screens/teacher/active_session_screen.dart';
import 'package:proyecto_asistencia/screens/teacher/course_form_screen.dart';
import 'package:proyecto_asistencia/screens/teacher/session_summary_screen.dart';
import 'package:proyecto_asistencia/screens/teacher/tabs/teacher_classes_tab.dart';
import 'package:proyecto_asistencia/screens/teacher/tabs/teacher_history_tab.dart';
import 'package:proyecto_asistencia/screens/teacher/tabs/teacher_profile_tab.dart';
import 'package:proyecto_asistencia/screens/teacher/tabs/teacher_reports_tab.dart';
import 'package:proyecto_asistencia/screens/teacher/teacher_gate.dart';
import 'package:proyecto_asistencia/screens/teacher/teacher_home_screen.dart';
import 'package:proyecto_asistencia/services/teacher_backend.dart';

import 'fakes/fake_class_signal_radio.dart';
import 'fakes/fake_student_backend.dart';
import 'helpers.dart';
import 'test_fonts.dart';

Widget _home(FakeTeacherBackend b) => TeacherHomeScreen(
  uid: FakeTeacherBackend.uid,
  email: FakeTeacherBackend.email,
  authDisplayName: FakeTeacherBackend.name,
  backend: b,
  signalRadio: FakeClassSignalRadio(),
);

/// Backend de prueba con un acceso distinto (para TeacherGate).
class _AccessBackend extends FakeTeacherBackend {
  _AccessBackend(this.access);
  final TeacherAccess access;
  @override
  Future<TeacherAccess> checkAccess() async => access;
}

/// Desmonta las pantallas (la sesión activa tiene un temporizador).
Future<void> _unmount(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox());

void main() {
  setUpAll(loadRealFonts);

  group('Acceso del docente (TeacherGate)', () {
    testWidgets('autorizado: muestra la vista del docente', (tester) async {
      useTallView(tester);
      await tester.pumpWidget(
        wrap(
          TeacherGate(
            uid: 'demo-teacher',
            email: FakeTeacherBackend.email,
            backend: FakeTeacherBackend(),
          ),
        ),
      );
      await pumpFrames(tester);
      expect(find.text('Mis clases'), findsOneWidget);
      expect(find.text('Portal Docente'), findsOneWidget);
    });

    testWidgets('sin autorización: no entra a la vista del docente', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          TeacherGate(
            uid: 'x',
            email: 'otro@udla.edu.co',
            backend: _AccessBackend(TeacherAccess.notAuthorized),
          ),
        ),
      );
      await pumpFrames(tester);
      expect(
        find.text('Cuenta docente pendiente de autorización'),
        findsOneWidget,
      );
      expect(find.text('Mis clases'), findsNothing);
    });

    testWidgets('correo sin verificar: pide verificarlo', (tester) async {
      await tester.pumpWidget(
        wrap(
          TeacherGate(
            uid: 'x',
            email: 'd@udla.edu.co',
            backend: _AccessBackend(TeacherAccess.emailNotVerified),
          ),
        ),
      );
      await pumpFrames(tester);
      expect(find.text('Verifica tu correo'), findsOneWidget);
      expect(find.text('Reenviar correo'), findsOneWidget);
    });
  });

  group('Vista del docente (datos de prueba)', () {
    testWidgets('las 4 pestañas cargan sin errores', (tester) async {
      useTallView(tester);
      await tester.pumpWidget(wrap(_home(FakeTeacherBackend())));
      await pumpFrames(tester);
      expect(find.textContaining('Modo demostración'), findsNothing);
      expect(find.text('Sesión en curso'), findsOneWidget);
      expect(find.text('Mis asignaturas'), findsOneWidget);

      await tester.tap(find.text('Historial'));
      await pumpFrames(tester);
      expect(find.text('Historial de clases'), findsWidgets);

      await tester.tap(find.text('Reportes'));
      await pumpFrames(tester);
      expect(find.text('Reportes de asistencia'), findsOneWidget);
      expect(find.text('Alerta temprana'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('Ejemplo: no pude registrar'),
        400,
      );
      expect(find.textContaining('Ejemplo: no pude registrar'), findsOneWidget);

      await tester.tap(find.text('Perfil'));
      await pumpFrames(tester);
      expect(find.text(FakeTeacherBackend.email), findsOneWidget);
      expect(find.text('Señal de la clase'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'sesión en curso → finalizar → resumen → justificar inasistencia',
      (tester) async {
        useTallView(tester);
        final backend = FakeTeacherBackend();
        await tester.pumpWidget(wrap(_home(backend)));
        await pumpFrames(tester);

        await tester.tap(find.text('Ver sesión en curso'));
        await pumpFrames(tester);
        expect(find.byType(ActiveSessionScreen), findsOneWidget);
        expect(find.text('Asistencia registrada: 7 / 11'), findsOneWidget);
        // Todos los pendientes se pueden marcar a mano (tengan o no cuenta);
        // la invitación pendiente no aparece en la planilla.
        expect(find.text('Marcar presente'), findsNWidgets(4));

        // Registro manual de una excepción.
        await tester.tap(find.text('Marcar presente').first);
        await pumpFrames(tester);
        await tester.tap(find.text('Registrar'));
        await pumpFrames(tester);
        expect(find.text('Asistencia registrada: 8 / 11'), findsOneWidget);
        expect(find.textContaining('Registro manual'), findsOneWidget);

        await tester.tap(find.text('Finalizar asistencia'));
        await pumpFrames(tester);
        await tester.tap(find.text('Finalizar'));
        await pumpFrames(tester, frames: 10);
        expect(find.byType(SessionSummaryScreen), findsOneWidget);
        expect(find.text('Sesión finalizada con éxito'), findsOneWidget);

        await tester.tap(find.text('Justificar').first);
        await pumpFrames(tester);
        expect(find.text('Inasistencia justificada'), findsOneWidget);
        await _unmount(tester);
      },
    );

    testWidgets('iniciar asistencia elige duración y abre la sesión', (
      tester,
    ) async {
      useTallView(tester);
      await tester.pumpWidget(wrap(_home(FakeTeacherBackend())));
      await pumpFrames(tester);
      // "Bases de Datos" no tiene sesión activa.
      await tester.tap(find.text('Iniciar asistencia').first);
      await pumpFrames(tester);
      expect(find.text('Configurar duración'), findsOneWidget);
      await tester.tap(find.text('10 min'));
      await tester.tap(find.text('Iniciar sesión de asistencia'));
      await pumpFrames(tester, frames: 10);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(find.text('REGISTRO ABIERTO'), findsOneWidget);
      expect(find.text('Asistencia registrada: 0 / 8'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('crear clase con estudiante manual', (tester) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      await tester.pumpWidget(
        wrap(CourseFormScreen(backend: backend, teacherName: 'Docente')),
      );
      await pumpFrames(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la asignatura *'),
        'Sistemas Distribuidos',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre completo'),
        'Ana Pérez',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Código estudiantil'),
        '12345',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Correo institucional'),
        'Ana.Perez@udla.edu.co',
      );
      await tester.ensureVisible(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      await tester.tap(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      final mainList = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Crear clase con 1 estudiantes'),
        300,
        scrollable: mainList,
      );
      expect(find.text('Crear clase con 1 estudiantes'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Por confirmar (1)'),
        -300,
        scrollable: mainList,
      );
      expect(find.text('Por confirmar (1)'), findsOneWidget);
      expect(find.text('La invitación se enviará al guardar'), findsOneWidget);

      final save = find.text('Crear clase con 1 estudiantes');
      await tester.ensureVisible(save);
      await pumpFrames(tester);
      await tester.tap(save);
      await pumpFrames(tester);
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final course = data.courses.firstWhere(
        (c) => c.name == 'Sistemas Distribuidos',
      );
      // Agregado a mano: queda como invitación pendiente.
      final list = data.currentListOf(course.id);
      expect(list.single.email, 'ana.perez@udla.edu.co');
      expect(list.single.status, EnrollmentStatus.invited);
      expect(data.enrolledCount(course.id), 0);
    });

    testWidgets('editar: invitar se envía al momento y reinvitar', (
      tester,
    ) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final course = data.courses.firstWhere(
        (c) => data
            .currentListOf(c.id)
            .any((e) => e.status == EnrollmentStatus.invited),
      );
      // Los invitados ya crearon su cuenta (su código está registrado).
      for (final e in data.currentListOf(course.id)) {
        if (e.status == EnrollmentStatus.invited) {
          backend.registeredCodes[e.code] = e.email;
        }
      }
      await tester.pumpWidget(
        wrap(
          CourseFormScreen(
            backend: backend,
            teacherName: 'Docente',
            course: course,
            enrollments: data.enrollmentsOf(course.id),
          ),
        ),
      );
      await pumpFrames(tester);
      final awaiting = data.awaitingCount(course.id);
      expect(find.text('Por confirmar ($awaiting)'), findsOneWidget);
      expect(find.text('Registrado · aún no abre la invitación'), findsWidgets);

      // Invitar: queda guardado sin pulsar "Guardar cambios".
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre completo'),
        'Ana Pérez',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Código estudiantil'),
        '12345',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Correo institucional'),
        'ana.perez@udla.edu.co',
      );
      await tester.ensureVisible(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      await tester.tap(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      final after = (await tester.runAsync(() => backend.watch('x').first))!;
      final ana = after.enrollmentFor(course.id, 'ana.perez@udla.edu.co');
      expect(ana?.status, EnrollmentStatus.invited);
      expect(find.text('Por confirmar (${awaiting + 1})'), findsOneWidget);

      // Reinvitar una invitación pendiente.
      final reinvite = find.text('Reinvitar').first;
      await tester.ensureVisible(reinvite);
      await pumpFrames(tester);
      await tester.tap(reinvite);
      await pumpFrames(tester);
      expect(backend.renewed, hasLength(1));
    });

    testWidgets('si el estudiante acepta con el formulario abierto, pasa a '
        'inscritos', (tester) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final course = data.courses.firstWhere(
        (c) => data
            .currentListOf(c.id)
            .any((e) => e.status == EnrollmentStatus.invited),
      );
      final invited = data
          .currentListOf(course.id)
          .firstWhere((e) => e.status == EnrollmentStatus.invited);
      final live = ValueNotifier(TeacherState.data(data));
      await tester.pumpWidget(
        wrap(
          CourseFormScreen(
            backend: backend,
            teacherName: 'Docente',
            course: course,
            enrollments: data.enrollmentsOf(course.id),
            state: live,
          ),
        ),
      );
      await pumpFrames(tester);
      final joined = data.joinedCount(course.id);
      final awaiting = data.awaitingCount(course.id);
      expect(find.text('$joined inscritos'), findsOneWidget);

      // El estudiante acepta: activo y con la invitación recibida.
      live.value = TeacherState.data(
        TeacherSnapshot(
          courses: data.courses,
          sessions: data.sessions,
          attendance: data.attendance,
          enrollments: [
            for (final e in data.enrollments)
              e.id == invited.id
                  ? e.copyWith(
                      status: EnrollmentStatus.active,
                      studentSeenAt: DateTime.now(),
                    )
                  : e,
          ],
        ),
      );
      await pumpFrames(tester);
      expect(find.text('${joined + 1} inscritos'), findsOneWidget);
      expect(
        find.text('Por confirmar (${awaiting - 1})'),
        awaiting > 1 ? findsOneWidget : findsNothing,
      );
      expect(find.text('Invitación enviada · aún no la recibe'), findsNothing);
    });

    testWidgets('verificar: avisa si todavía no se ha registrado', (
      tester,
    ) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final course = data.courses.firstWhere(
        (c) => data
            .currentListOf(c.id)
            .any((e) => e.status == EnrollmentStatus.invited),
      );
      await tester.pumpWidget(
        wrap(
          CourseFormScreen(
            backend: backend,
            teacherName: 'Docente',
            course: course,
            enrollments: data.enrollmentsOf(course.id),
          ),
        ),
      );
      await pumpFrames(tester);
      expect(find.text('No se ha registrado en la app'), findsWidgets);
      final verify = find.text('Verificar').first;
      await tester.ensureVisible(verify);
      await pumpFrames(tester);
      await tester.tap(verify);
      await pumpFrames(tester);
      expect(
        find.textContaining('todavía no se ha registrado'),
        findsOneWidget,
      );
      expect(backend.renewed, isEmpty);
    });

    testWidgets('invitar: el código debe ser de esa cuenta', (tester) async {
      useTallView(tester);
      final backend = FakeTeacherBackend()
        ..registeredCodes['12345'] = 'otra.persona@udla.edu.co';
      await tester.pumpWidget(
        wrap(CourseFormScreen(backend: backend, teacherName: 'Docente')),
      );
      await pumpFrames(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre completo'),
        'Cualquier nombre',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Código estudiantil'),
        '12345',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Correo institucional'),
        'ana.perez@udla.edu.co',
      );
      await tester.ensureVisible(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      await tester.tap(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      expect(find.textContaining('es de otra cuenta'), findsOneWidget);
      expect(find.text('Crear clase sin estudiantes'), findsOneWidget);
    });

    testWidgets('quitar pide confirmar y queda en "Estuvieron en la clase"', (
      tester,
    ) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final course = data.courses.firstWhere((c) => data.joinedCount(c.id) > 0);
      final student = data
          .currentListOf(course.id)
          .firstWhere((e) => e.isJoined);
      await tester.pumpWidget(
        wrap(
          CourseFormScreen(
            backend: backend,
            teacherName: 'Docente',
            course: course,
            enrollments: data.enrollmentsOf(course.id),
          ),
        ),
      );
      await pumpFrames(tester);
      final remove = find.descendant(
        of: find.widgetWithText(ListTile, student.name),
        matching: find.byTooltip('Quitar de la lista'),
      );
      await tester.ensureVisible(remove);
      await pumpFrames(tester);
      await tester.tap(remove);
      await pumpFrames(tester);
      expect(find.text('¿Quitar a ${student.name}?'), findsOneWidget);
      await tester.tap(find.text('Quitar'));
      await pumpFrames(tester);
      final after = (await tester.runAsync(() => backend.watch('x').first))!;
      expect(
        after.enrollmentFor(course.id, student.email)?.status,
        EnrollmentStatus.removed,
      );
      expect(find.textContaining('Estuvieron en la clase'), findsOneWidget);
      expect(find.text('Invitar'), findsWidgets);
    });

    testWidgets('si un estudiante cancela, el docente recibe el aviso', (
      tester,
    ) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      await tester.pumpWidget(wrap(_home(backend)));
      await pumpFrames(tester);
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final student = data.enrollments.firstWhere(
        (e) => e.isActive && data.courseById(e.courseId) != null,
      );
      backend.studentSets(student.email, EnrollmentStatus.withdrawn);
      await pumpFrames(tester);
      expect(find.textContaining('${student.name} canceló'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('mensaje de un estudiante: aviso y campana', (tester) async {
      useTallView(tester);
      final backend = FakeTeacherBackend();
      await tester.pumpWidget(wrap(_home(backend)));
      await pumpFrames(tester);
      final data = (await tester.runAsync(() => backend.watch('x').first))!;
      final st = data.enrollments.firstWhere(
        (e) => e.isJoined && data.courseById(e.courseId) != null,
      );
      backend.studentReports(
        Incident(
          id: 'msg1',
          studentUid: 'u1',
          email: st.email,
          courseId: st.courseId,
          message: 'No me detecta la señal',
          createdAt: DateTime.now(),
        ),
      );
      await pumpFrames(tester);
      expect(find.textContaining('te envió un mensaje'), findsOneWidget);
      await tester.tap(find.byTooltip(RegExp('^Avisos')));
      await pumpFrames(tester);
      expect(find.text('Mensajes de estudiantes'), findsOneWidget);
      final tile = find.ancestor(
        of: find.textContaining('No me detecta la señal').last,
        matching: find.byType(ListTile),
      );
      await tester.tap(find.descendant(of: tile, matching: find.text('Visto')));
      await pumpFrames(tester);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining('No me detecta la señal'),
        ),
        findsNothing,
      );
      await _unmount(tester);
    });

    testWidgets('salir con cambios sin guardar pide confirmar', (tester) async {
      useTallView(tester);
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => CourseFormScreen(
                    backend: FakeTeacherBackend(),
                    teacherName: 'Docente',
                  ),
                ),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await pumpFrames(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la asignatura *'),
        'Bases de Datos',
      );
      await pumpFrames(tester);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.maybePop();
      await pumpFrames(tester);
      expect(find.text('¿Salir sin guardar?'), findsOneWidget);
      await tester.tap(find.text('Salir sin guardar'));
      await pumpFrames(tester);
      expect(find.text('abrir'), findsOneWidget);
    });

    testWidgets('validaciones del formulario', (tester) async {
      useTallView(tester);
      await tester.pumpWidget(
        wrap(
          CourseFormScreen(
            backend: FakeTeacherBackend(),
            teacherName: 'Docente',
          ),
        ),
      );
      await pumpFrames(tester);
      await tester.ensureVisible(find.text('Crear clase sin estudiantes'));
      await pumpFrames(tester);
      await tester.tap(find.text('Crear clase sin estudiantes'));
      await pumpFrames(tester);
      expect(find.text('Escribe el nombre de la asignatura.'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Código estudiantil'),
        '12',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre completo'),
        'Ana',
      );
      await tester.ensureVisible(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      await tester.tap(find.text('Invitar a la clase'));
      await pumpFrames(tester);
      expect(
        find.text('El código debe tener entre 5 y 15 dígitos.'),
        findsOneWidget,
      );
    });
  });

  group('Sin desbordamientos (320 dp, 130 %)', () {
    late TeacherState state;
    setUpAll(() async {
      state = TeacherState.data(await FakeTeacherBackend().watch('x').first);
    });

    expectNoOverflow(
      'Clases',
      () => TeacherClassesTab(
        state: state,
        teacherName: 'María Fernanda Rodríguez Castañeda',
        faculty: 'Facultad de Ciencias Básicas',
        onCreate: () {},
        onEdit: (_) {},
        onDelete: (_) {},
        onStart: (_) {},
        onOpenSession: (_) {},
      ),
    );
    expectNoOverflow(
      'Historial',
      () => TeacherHistoryTab(
        state: state,
        onOpenSummary: (_) {},
        onExportPdf: (_) {},
        onExportExcel: (_) {},
      ),
    );
    expectNoOverflow(
      'Reportes',
      () => TeacherReportsTab(
        state: state,
        onExportPdf: (_) {},
        onExportExcel: (_) {},
      ),
    );
    expectNoOverflow(
      'Perfil',
      () => TeacherProfileTab(
        displayName: 'Docente',
        email: FakeTeacherBackend.email,
        profile: null,
        state: state,
        backend: FakeTeacherBackend(),
      ),
    );
    expectNoOverflow(
      'Formulario',
      () => CourseFormScreen(backend: FakeTeacherBackend(), teacherName: 'D'),
    );
    expectNoOverflow('Formulario con lista', () {
      final data = state.data!;
      final c = data.courses.firstWhere((c) => data.awaitingCount(c.id) > 0);
      return CourseFormScreen(
        backend: FakeTeacherBackend(),
        teacherName: 'D',
        course: c,
        enrollments: data.enrollmentsOf(c.id),
      );
    });
    expectNoOverflow(
      'Resumen',
      () => SessionSummaryScreen(
        sessionId: state.data!.heldSessions().first.id,
        state: ValueNotifier(state),
        backend: FakeTeacherBackend(),
        teacherName: 'D',
      ),
    );
  });

  testWidgets('sin desbordamientos (320 dp, 130 %): Sesión activa', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final state = TeacherState.data(
      (await tester.runAsync(() => FakeTeacherBackend().watch('x').first))!,
    );
    await tester.pumpWidget(
      wrap(
        ActiveSessionScreen(
          sessionId: 'demo-open',
          state: ValueNotifier(state),
          backend: FakeTeacherBackend(),
          radio: FakeClassSignalRadio(),
          onFinished: (_) {},
        ),
        textScale: 1.3,
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });
}

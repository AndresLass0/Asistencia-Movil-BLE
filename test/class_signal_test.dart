import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proyecto_asistencia/models/class_signal_code.dart';
import 'package:proyecto_asistencia/models/teacher_snapshot.dart';
import 'package:proyecto_asistencia/screens/teacher/active_session_screen.dart';
import 'package:proyecto_asistencia/services/class_signal.dart';
import 'package:proyecto_asistencia/widgets/signal_diagnostic_dialog.dart';

import 'fakes/fake_class_signal_radio.dart';
import 'fakes/fake_teacher_backend.dart';
import 'helpers.dart';

void main() {
  group('ClassSignalCode', () {
    const token = '0123456789abcdef';

    test('tagFrom lee la etiqueta de cualquier señal de la app', () {
      final uuid = ClassSignalCode.uuidFor('sesion1', token);
      expect(ClassSignalCode.tagFrom(uuid), ClassSignalCode.tagFor('sesion1'));
      expect(
        ClassSignalCode.tagFrom('0000180f-0000-1000-8000-00805f9b34fb'),
        isNull,
      );
    });

    test('el UUID tiene prefijo, etiqueta de la sesión y código', () {
      final uuid = ClassSignalCode.uuidFor('sesion1', token);
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(uuid),
        isTrue,
      );
      expect(uuid.replaceAll('-', ''), startsWith(ClassSignalCode.prefix));
      expect(uuid.replaceAll('-', ''), endsWith(token));
    });

    test('lee el código de la señal de su sesión (con o sin guiones)', () {
      final uuid = ClassSignalCode.uuidFor('sesion1', token);
      expect(ClassSignalCode.tokenFrom(uuid, 'sesion1'), token);
      expect(ClassSignalCode.tokenFrom(uuid.toUpperCase(), 'sesion1'), token);
      expect(
        ClassSignalCode.tokenFrom(uuid.replaceAll('-', ''), 'sesion1'),
        token,
      );
    });

    test('ignora la señal de otra sesión y otros dispositivos', () {
      final uuid = ClassSignalCode.uuidFor('sesion1', token);
      expect(ClassSignalCode.tokenFrom(uuid, 'sesion2'), isNull);
      expect(
        ClassSignalCode.tokenFrom('0000180f-0000-1000-8000-00805f9b34fb', 'x'),
        isNull,
      );
      expect(ClassSignalCode.tokenFrom('180f', 'sesion1'), isNull);
    });

    test('la etiqueta es estable y los códigos son de 16 hex', () {
      expect(ClassSignalCode.tagFor('abc'), ClassSignalCode.tagFor('abc'));
      expect(ClassSignalCode.tagFor('abc'), hasLength(4));
      final r = Random(1);
      final a = ClassSignalCode.newToken(r);
      final b = ClassSignalCode.newToken(r);
      expect(ClassSignalCode.isToken(a), isTrue);
      expect(a, isNot(b));
    });
  });

  group('findClassSignal', () {
    test('devuelve el código de la sesión y deja de escanear', () async {
      final radio = FakeClassSignalRadio();
      final future = findClassSignal(radio, 'sesion1');
      await Future<void>.delayed(Duration.zero);
      expect(radio.scanning, isTrue);
      radio.receive(['0000180f-0000-1000-8000-00805f9b34fb']);
      radio.receive([ClassSignalCode.uuidFor('otra', '1111111111111111')]);
      radio.receive([ClassSignalCode.uuidFor('sesion1', '2222222222222222')]);
      final scan = await future;
      expect(scan.token, '2222222222222222');
      expect(radio.scanning, isFalse);
    });

    test('otros dispositivos pero no la clase: "no encontrada"', () async {
      final radio = FakeClassSignalRadio();
      final pending = findClassSignal(
        radio,
        'sesion1',
        timeout: const Duration(milliseconds: 60),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      radio.receive(['0000180f-0000-1000-8000-00805f9b34fb']); // otro aparato
      final scan = await pending;
      expect(scan.problem, SignalProblem.notFound);
      expect(radio.scanning, isFalse);
    });

    test('ningún dispositivo: el sistema bloquea la búsqueda', () async {
      final radio = FakeClassSignalRadio();
      final scan = await findClassSignal(
        radio,
        'sesion1',
        timeout: const Duration(milliseconds: 30),
      );
      expect(scan.problem, SignalProblem.scanBlocked);
      expect(radio.scanning, isFalse);
    });

    test('Bluetooth apagado: no escanea', () async {
      final radio = FakeClassSignalRadio(problem: SignalProblem.bluetoothOff);
      final scan = await findClassSignal(radio, 'sesion1');
      expect(scan.problem, SignalProblem.bluetoothOff);
      expect(radio.scanning, isFalse);
    });
  });

  group('ClassSignalEmitter', () {
    testWidgets('guarda el código, luego lo emite y lo cambia cada 30 s', (
      tester,
    ) async {
      final radio = FakeClassSignalRadio();
      final published = <(String, String)>[];
      final advertisedBeforePublish = <bool>[];
      final emitter = ClassSignalEmitter(
        sessionId: 's1',
        radio: radio,
        random: Random(7),
        publish: (c, p) async {
          // Al guardar, el código nuevo aún no se ha anunciado.
          advertisedBeforePublish.add(
            radio.advertised.any(
              (u) => ClassSignalCode.tokenFrom(u, 's1') == c,
            ),
          );
          published.add((c, p));
        },
      );
      await emitter.start();
      expect(emitter.status, EmitterStatus.emitting);
      expect(published, hasLength(1));
      expect(published.first.$1, published.first.$2);
      expect(
        ClassSignalCode.tokenFrom(radio.advertised.single, 's1'),
        published.first.$1,
      );

      await tester.pump(ClassSignalCode.rotation + const Duration(seconds: 1));
      await tester.pump();
      expect(published, hasLength(2));
      // El anterior es el que se emitía antes.
      expect(published[1].$2, published[0].$1);
      expect(
        ClassSignalCode.tokenFrom(radio.advertised.last, 's1'),
        published[1].$1,
      );

      expect(advertisedBeforePublish, [false, false]);

      await emitter.stop();
      expect(radio.advertising, isFalse);
      await tester.pump(ClassSignalCode.rotation * 2);
      expect(published, hasLength(2));
      emitter.dispose();
    });

    testWidgets('sin conexión no anuncia un código que no se guardó', (
      tester,
    ) async {
      final radio = FakeClassSignalRadio();
      final emitter = ClassSignalEmitter(
        sessionId: 's1',
        radio: radio,
        publish: (_, _) async => throw Exception('sin red'),
      );
      await emitter.start();
      expect(emitter.status, EmitterStatus.offline);
      expect(radio.advertised, isEmpty);
      emitter.dispose();
    });

    testWidgets('permiso denegado por el servidor no se muestra como sin red', (
      tester,
    ) async {
      final radio = FakeClassSignalRadio();
      final emitter = ClassSignalEmitter(
        sessionId: 's1',
        radio: radio,
        publish: (_, _) async => throw FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
        ),
      );
      await emitter.start();
      expect(emitter.status, EmitterStatus.rejected);
      expect(radio.advertised, isEmpty);
      emitter.dispose();
    });

    testWidgets('Bluetooth apagado o sin permiso: no guarda nada', (
      tester,
    ) async {
      for (final (problem, status) in [
        (SignalProblem.bluetoothOff, EmitterStatus.bluetoothOff),
        (SignalProblem.permissionDenied, EmitterStatus.permissionDenied),
        (SignalProblem.unsupported, EmitterStatus.unsupported),
      ]) {
        var calls = 0;
        final emitter = ClassSignalEmitter(
          sessionId: 's1',
          radio: FakeClassSignalRadio(problem: problem),
          publish: (_, _) async => calls++,
        );
        await emitter.start();
        expect(emitter.status, status);
        expect(calls, 0);
        emitter.dispose();
      }
    });

    testWidgets('si falla al emitir, Reintentar vuelve a empezar', (
      tester,
    ) async {
      final radio = FakeClassSignalRadio(failAdvertising: SignalProblem.failed);
      final emitter = ClassSignalEmitter(
        sessionId: 's1',
        radio: radio,
        publish: (_, _) async {},
      );
      await emitter.start();
      expect(emitter.status, EmitterStatus.failed);
      radio.failAdvertising = null;
      await emitter.retry();
      expect(emitter.status, EmitterStatus.emitting);
      emitter.dispose();
    });
  });

  testWidgets('la sesión activa emite la señal y la detiene al salir', (
    tester,
  ) async {
    useTallView(tester);
    final backend = FakeTeacherBackend();
    final radio = FakeClassSignalRadio();
    final state = TeacherState.data(
      (await tester.runAsync(() => backend.watch('x').first))!,
    );
    await tester.pumpWidget(
      wrap(
        ActiveSessionScreen(
          sessionId: 'demo-open',
          state: ValueNotifier(state),
          backend: backend,
          radio: radio,
          onFinished: (_) {},
        ),
      ),
    );
    await pumpFrames(tester);
    expect(find.text('Emitiendo la señal de la clase'), findsOneWidget);
    expect(backend.publishedSignals, isNotEmpty);
    expect(backend.publishedSignals.first.$1, 'demo-open');
    expect(radio.advertising, isTrue);

    await tester.pumpWidget(const SizedBox());
    expect(radio.advertising, isFalse);
  });

  testWidgets('sin Bluetooth, la sesión activa lo indica y deja reintentar', (
    tester,
  ) async {
    useTallView(tester);
    final backend = FakeTeacherBackend();
    final radio = FakeClassSignalRadio(problem: SignalProblem.bluetoothOff);
    final state = TeacherState.data(
      (await tester.runAsync(() => backend.watch('x').first))!,
    );
    await tester.pumpWidget(
      wrap(
        ActiveSessionScreen(
          sessionId: 'demo-open',
          state: ValueNotifier(state),
          backend: backend,
          radio: radio,
          onFinished: (_) {},
        ),
      ),
    );
    await pumpFrames(tester);
    expect(find.text('El Bluetooth está apagado'), findsOneWidget);
    expect(backend.publishedSignals, isEmpty);

    radio.problem = null;
    await tester.tap(find.text('Reintentar'));
    await pumpFrames(tester);
    expect(find.text('Emitiendo la señal de la clase'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('Probar la señal', () {
    Future<FakeClassSignalRadio> open(WidgetTester tester) async {
      final radio = FakeClassSignalRadio();
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showSignalDiagnostic(
                context,
                radio: radio,
                expectedTag: ClassSignalCode.tagFor('sesion1'),
                duration: const Duration(seconds: 2),
              ),
              child: const Text('probar'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('probar'));
      await tester.pump();
      await tester.pump();
      return radio;
    }

    testWidgets('capta la señal de la sesión', (tester) async {
      final radio = await open(tester);
      radio.receive([ClassSignalCode.uuidFor('sesion1', '0123456789abcdef')]);
      await tester.pump();
      expect(find.textContaining('sí capta la señal'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.tap(find.text('Cerrar'));
      await tester.pump();
    });

    testWidgets('sin ningún anuncio: búsqueda bloqueada', (tester) async {
      await open(tester);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.textContaining('bloqueando'), findsOneWidget);
    });

    testWidgets('otros aparatos pero no la clase', (tester) async {
      final radio = await open(tester);
      radio.receive(['0000180f-0000-1000-8000-00805f9b34fb']);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.textContaining('sí busca'), findsOneWidget);
    });
  });
}

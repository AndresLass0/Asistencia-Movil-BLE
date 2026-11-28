import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proyecto_asistencia/models/user_profile.dart';
import 'package:proyecto_asistencia/screens/auth_gate.dart';

import 'helpers.dart';

const _teacher = UserProfile(
  name: 'Docente',
  email: 'docente@udla.edu.co',
  role: UserRole.teacher,
  code: '12345',
  faculty: '',
  bleEnabled: false,
);

void main() {
  // Regresión: al renovar el token, AuthGate se reconstruye. Si RoleGate
  // abría una lectura nueva del perfil en cada reconstrucción, TeacherGate se
  // reiniciaba, renovaba otra vez el token y la app quedaba en un bucle en
  // "Verificando tu cuenta docente…".
  testWidgets('RoleGate abre la lectura del perfil una sola vez', (
    tester,
  ) async {
    var opened = 0;
    final profile = StreamController<UserProfile?>.broadcast();
    addTearDown(profile.close);
    var builds = 0;

    Widget gate(String displayName) => wrap(
      RoleGate(
        uid: 'u1',
        email: 'docente@udla.edu.co',
        displayName: displayName,
        watchProfile: (_) {
          opened++;
          return profile.stream;
        },
        viewBuilder: (role) {
          builds++;
          return Text('vista ${role.name}');
        },
      ),
    );

    await tester.pumpWidget(gate(''));
    profile.add(_teacher);
    await tester.pump();
    expect(find.text('vista teacher'), findsOneWidget);

    // Varias reconstrucciones (renovación del token, cambio de nombre…).
    for (var i = 0; i < 5; i++) {
      await tester.pumpWidget(gate('Docente $i'));
    }
    expect(opened, 1);
    expect(find.text('vista teacher'), findsOneWidget);
    expect(builds, greaterThan(1)); // se reconstruye, pero no se reinicia
  });

  testWidgets('sin perfil muestra la vista del estudiante', (tester) async {
    await tester.pumpWidget(
      wrap(
        RoleGate(
          uid: 'u2',
          email: 'ana@udla.edu.co',
          watchProfile: (_) => Stream.value(null),
          viewBuilder: (role) => Text('vista ${role.name}'),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('vista student'), findsOneWidget);
  });
}

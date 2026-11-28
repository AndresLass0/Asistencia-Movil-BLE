import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../models/user_profile.dart';
import '../services/user_profile_service.dart';
import 'email_verification_gate.dart';
import 'home_screen.dart';
import 'login_screen.dart';
import 'teacher/teacher_gate.dart';

/// Decide la pantalla según el estado de la sesión.
/// Firebase restaura la sesión guardada en el dispositivo automáticamente,
/// por eso el usuario no tiene que iniciar sesión cada vez que abre la app.
///
/// Usa `userChanges()` (y no solo `authStateChanges()`) para reconstruir
/// también cuando cambia el perfil, p. ej. el nombre recién registrado.
///
/// Es el **único** que alterna entre Login y la vista principal. Con sesión,
/// [EmailVerificationGate] exige el correo verificado y después [RoleGate]
/// elige la vista del estudiante o la del docente.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.userChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _Loading();
        }
        final user = snapshot.data;
        if (user == null) return const LoginScreen();
        return EmailVerificationGate(
          key: ValueKey('verify-${user.uid}'),
          email: user.email ?? '',
          verified: user.emailVerified,
          child: RoleGate(
            key: ValueKey('role-${user.uid}'),
            uid: user.uid,
            email: user.email ?? '',
            displayName: user.displayName ?? '',
          ),
        );
      },
    );
  }
}

/// Elige la vista según el rol guardado en `users/{uid}`.
///
/// El rol del perfil solo decide qué pantalla mostrar; los permisos de
/// docente los concede la institución (`teachers/{correo}`) y los aplican
/// las reglas. Sin perfil (o si no se puede leer) se muestra la vista del
/// estudiante, como antes.
///
/// La lectura del perfil se abre **una sola vez por cuenta**. `AuthGate` se
/// reconstruye cada vez que Firebase renueva el token (`userChanges()`); si
/// cada reconstrucción abriera una lectura nueva, `TeacherGate` se
/// reiniciaría, volvería a renovar el token y la app quedaría en un bucle en
/// "Verificando tu cuenta docente…".
class RoleGate extends StatefulWidget {
  const RoleGate({
    super.key,
    required this.uid,
    required this.email,
    this.displayName = '',
    this.watchProfile = UserProfileService.watch,
    @visibleForTesting this.viewBuilder,
  });

  final String uid;
  final String email;
  final String displayName;
  final Stream<UserProfile?> Function(String uid) watchProfile;

  /// Solo pruebas: reemplaza las vistas reales (que usan Firebase).
  final Widget Function(UserRole role)? viewBuilder;

  @override
  State<RoleGate> createState() => _RoleGateState();
}

class _RoleGateState extends State<RoleGate> {
  late Stream<UserProfile?> _profile = widget.watchProfile(widget.uid);

  @override
  void didUpdateWidget(RoleGate old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _profile = widget.watchProfile(widget.uid);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<UserProfile?>(
      stream: _profile,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const _Loading();
        }
        final teacher = !snap.hasError && snap.data?.role == UserRole.teacher;
        final custom = widget.viewBuilder;
        if (custom != null) {
          return custom(teacher ? UserRole.teacher : UserRole.student);
        }
        if (teacher) {
          return TeacherGate(
            key: ValueKey('teacher-${widget.uid}'),
            uid: widget.uid,
            email: widget.email,
            authDisplayName: widget.displayName,
          );
        }
        return HomeScreen(
          key: ValueKey('student-${widget.uid}'),
          uid: widget.uid,
          email: widget.email,
          authDisplayName: widget.displayName,
        );
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator(color: AppColors.primary)),
    );
  }
}

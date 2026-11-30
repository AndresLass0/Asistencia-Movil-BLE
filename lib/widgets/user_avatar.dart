import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../services/profile_photo.dart';

/// Avatar del usuario: su foto de perfil ([ProfilePhoto.current]) si la
/// subió; si no, la foto de la cuenta de Firebase o su inicial.
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Uint8List?>(
    valueListenable: ProfilePhoto.current,
    builder: (context, uploaded, _) => _build(uploaded),
  );

  Widget _build(Uint8List? uploaded) {
    // Sin Firebase inicializado (error de arranque o pruebas) se muestra "U".
    final user = Firebase.apps.isEmpty
        ? null
        : FirebaseAuth.instance.currentUser;
    final ImageProvider? photo = uploaded != null
        ? MemoryImage(uploaded)
        : user?.photoURL != null
        ? NetworkImage(user!.photoURL!)
        : null;
    final label = (user?.displayName?.isNotEmpty ?? false)
        ? user!.displayName!
        : (user?.email ?? 'U');

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.primary,
        shape: BoxShape.circle,
        image: photo != null
            ? DecorationImage(image: photo, fit: BoxFit.cover)
            : null,
      ),
      alignment: Alignment.center,
      child: photo == null
          ? Text(
              (label.isEmpty ? 'U' : label.characters.first).toUpperCase(),
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: size * 0.42,
              ),
            )
          : null,
    );
  }
}

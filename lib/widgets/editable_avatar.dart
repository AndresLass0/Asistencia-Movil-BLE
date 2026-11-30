import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/ui_messages.dart';
import '../services/profile_photo.dart';
import 'user_avatar.dart';

/// Avatar del perfil con botón para subir o quitar la foto.
///
/// [onSave] guarda la foto (base64) o la quita (null); lo implementa el
/// backend de cada rol.
class EditableAvatar extends StatefulWidget {
  const EditableAvatar({super.key, required this.onSave, this.size = 96});

  final Future<void> Function(String? photo) onSave;
  final double size;

  @override
  State<EditableAvatar> createState() => _EditableAvatarState();
}

class _EditableAvatarState extends State<EditableAvatar> {
  bool _busy = false;

  Future<void> _change() async {
    final hasPhoto = ProfilePhoto.current.value != null;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Subir una foto'),
              onTap: () => Navigator.pop(sheet, 'pick'),
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: AppColors.required,
                ),
                title: const Text('Quitar la foto'),
                onTap: () => Navigator.pop(sheet, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final String? photo;
      if (action == 'pick') {
        photo = await ProfilePhoto.pick();
        if (photo == null) return; // canceló
      } else {
        photo = null;
      }
      await widget.onSave(photo);
      ProfilePhoto.show(photo ?? '');
      if (mounted) {
        showAppMessage(
          context,
          photo == null ? 'Foto quitada.' : 'Foto de perfil actualizada.',
        );
      }
    } on FormatException catch (e) {
      if (mounted) showAppMessage(context, e.message);
    } on TimeoutException {
      if (mounted) showAppMessage(context, 'Sin conexión. Inténtalo de nuevo.');
    } catch (e) {
      debugPrint('EditableAvatar: $e');
      if (mounted) showAppMessage(context, 'No se pudo guardar la foto.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Cambiar foto de perfil',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _busy ? null : _change,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.chip,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 4),
              ),
              child: UserAvatar(size: widget.size),
            ),
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: _busy
                    ? const Padding(
                        padding: EdgeInsets.all(8),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        Icons.photo_camera_outlined,
                        size: 18,
                        color: Colors.white,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

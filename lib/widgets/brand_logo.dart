import 'package:flutter/material.dart';

/// Logo de BioAsistencia: la señal de la clase (ondas) y la asistencia
/// registrada (chulito). Fuente: `assets/logo/logo.svg`; es el mismo diseño
/// del ícono de la app.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'BioAsistencia',
      image: true,
      child: Image.asset(
        'assets/logo/logo.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

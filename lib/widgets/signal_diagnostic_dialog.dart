import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../models/class_signal_code.dart';
import '../services/class_signal.dart';

/// Busca durante [duration] y muestra qué capta el Bluetooth del celular:
/// cuántos anuncios de dispositivos cercanos llegan y qué señales de
/// BioAsistencia (con su etiqueta de sesión) aparecen. Sirve para saber si
/// el problema es el escaneo del celular, la distancia o la sesión.
Future<void> showSignalDiagnostic(
  BuildContext context, {
  ClassSignalRadio radio = const BleClassSignalRadio(),
  String? expectedTag,
  Duration duration = const Duration(seconds: 15),
}) => showDialog<void>(
  context: context,
  builder: (_) => _SignalDiagnosticDialog(
    radio: radio,
    expectedTag: expectedTag,
    duration: duration,
  ),
);

class _SignalDiagnosticDialog extends StatefulWidget {
  const _SignalDiagnosticDialog({
    required this.radio,
    required this.expectedTag,
    required this.duration,
  });

  final ClassSignalRadio radio;
  final String? expectedTag;
  final Duration duration;

  @override
  State<_SignalDiagnosticDialog> createState() =>
      _SignalDiagnosticDialogState();
}

class _SignalDiagnosticDialogState extends State<_SignalDiagnosticDialog> {
  StreamSubscription<List<String>>? _sub;
  Timer? _timer;
  SignalProblem? _problem;
  Object? _error;
  bool _running = true;
  int _adverts = 0;
  final Set<String> _tags = {};

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final problem = await widget.radio.prepare(advertise: false);
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        _problem = problem;
        _running = false;
      });
      return;
    }
    _sub = widget.radio.scanServices().listen(
      (services) {
        if (!mounted) return;
        setState(() {
          _adverts++;
          for (final s in services) {
            final tag = ClassSignalCode.tagFrom(s);
            if (tag != null) _tags.add(tag);
          }
        });
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _error = e is SignalException ? (e.detail ?? e.problem) : e;
          _running = false;
        });
      },
    );
    _timer = Timer(widget.duration, _stop);
  }

  /// Termina la búsqueda: primero muestra el resultado y después detiene
  /// el Bluetooth (no hace falta esperar a que confirme).
  void _stop() {
    _timer?.cancel();
    final sub = _sub;
    _sub = null;
    if (mounted) setState(() => _running = false);
    sub?.cancel();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  String get _verdict {
    if (_problem != null) {
      return switch (_problem!) {
        SignalProblem.bluetoothOff => 'El Bluetooth está apagado.',
        SignalProblem.permissionDenied =>
          'Falta el permiso de Bluetooth ("Dispositivos cercanos").',
        SignalProblem.unsupported => 'Este dispositivo no tiene Bluetooth LE.',
        _ => 'No se pudo usar el Bluetooth.',
      };
    }
    if (_error != null) return 'El Bluetooth dio un error al buscar: $_error';
    final expected = widget.expectedTag;
    if (_tags.isNotEmpty) {
      if (expected == null || _tags.contains(expected)) {
        return 'Tu celular sí capta la señal de la clase. Vuelve a intentar '
            'el registro.';
      }
      return 'Tu celular capta una señal de BioAsistencia, pero de otra '
          'sesión (${_tags.join(', ')}; la tuya es $expected). Revisa que el '
          'docente tenga abierta la sesión de esta asignatura.';
    }
    if (_running) return 'Buscando…';
    if (_adverts == 0) {
      return 'No llegó ningún anuncio Bluetooth: el celular está bloqueando '
          'la búsqueda. Activa la Ubicación (GPS) y el permiso "Dispositivos '
          'cercanos" para BioAsistencia, y vuelve a probar.';
    }
    return 'Tu celular sí busca (llegaron $_adverts anuncios de otros '
        'dispositivos), pero no captó la señal de la clase. Acércate al '
        'docente y revisa que su pantalla de la sesión diga "Emitiendo".';
  }

  @override
  Widget build(BuildContext context) {
    final ok = _tags.isNotEmpty;
    return AlertDialog(
      title: const Text('Probar la señal'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_running) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          Text('Anuncios Bluetooth recibidos: $_adverts'),
          Text(
            'Señales de BioAsistencia: '
            '${_tags.isEmpty ? 'ninguna' : _tags.join(', ')}',
          ),
          if (widget.expectedTag != null)
            Text('Etiqueta de tu sesión: ${widget.expectedTag}'),
          const SizedBox(height: 12),
          Text(
            _verdict,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: ok ? AppColors.primary : AppColors.hint,
            ),
          ),
        ],
      ),
      actions: [
        if (_running)
          TextButton(onPressed: _stop, child: const Text('Detener'))
        else
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
      ],
    );
  }
}

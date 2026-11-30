import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:universal_ble/universal_ble.dart';

import '../models/class_signal_code.dart';

/// Por qué no se puede emitir o detectar la señal de la clase.
enum SignalProblem {
  /// El Bluetooth del celular está apagado.
  bluetoothOff,

  /// El usuario no concedió el permiso de Bluetooth.
  permissionDenied,

  /// El dispositivo no tiene Bluetooth LE o no es Android/iOS.
  unsupported,

  /// Se buscó la señal y no apareció (lejos del docente o sin emitir).
  notFound,

  /// El escaneo no vio **ningún** dispositivo Bluetooth: el sistema lo está
  /// bloqueando (en muchos Android hace falta tener la Ubicación activada).
  scanBlocked,

  /// Error del Bluetooth al emitir o buscar.
  failed,
}

class SignalException implements Exception {
  const SignalException(this.problem, [this.detail]);
  final SignalProblem problem;
  final Object? detail;

  @override
  String toString() => 'SignalException($problem, $detail)';
}

/// Acceso al Bluetooth del celular (inyectable en pruebas).
abstract class ClassSignalRadio {
  /// Pide permisos y comprueba que el Bluetooth esté encendido.
  /// Devuelve null si todo está listo.
  Future<SignalProblem?> prepare({required bool advertise});

  /// Escanea y entrega la lista de UUID de servicio de cada anuncio
  /// recibido. Cancelar la suscripción detiene el escaneo.
  Stream<List<String>> scanServices();

  /// Anuncia [uuid]. Lanza [SignalException] si falla.
  Future<void> startAdvertising(String uuid);

  Future<void> stopAdvertising();
}

/// [ClassSignalRadio] real, con el paquete `universal_ble`.
class BleClassSignalRadio implements ClassSignalRadio {
  const BleClassSignalRadio();

  static bool get _mobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<SignalProblem?> prepare({required bool advertise}) async {
    if (!_mobile) return SignalProblem.unsupported;
    try {
      await UniversalBle.requestPermissions();
    } catch (_) {
      return SignalProblem.permissionDenied;
    }
    // En iOS el estado empieza como "desconocido" mientras el sistema
    // inicia el Bluetooth: se espera un poco antes de decidir.
    var state = await UniversalBle.getBluetoothAvailabilityState();
    for (var i = 0; i < 6 && state == AvailabilityState.unknown; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      state = await UniversalBle.getBluetoothAvailabilityState();
    }
    final problem = switch (state) {
      AvailabilityState.poweredOn => null,
      AvailabilityState.unauthorized => SignalProblem.permissionDenied,
      AvailabilityState.unsupported => SignalProblem.unsupported,
      _ => SignalProblem.bluetoothOff,
    };
    if (problem != null || !advertise) return problem;
    // Emitir necesita que el chip permita el modo "periférico" (algunos
    // celulares solo pueden buscar señales, no emitirlas).
    try {
      final p = await UniversalBlePeripheral.getAvailabilityState();
      if (p == PeripheralReadinessState.unsupported) {
        return SignalProblem.unsupported;
      }
      if (p == PeripheralReadinessState.bluetoothOff) {
        return SignalProblem.bluetoothOff;
      }
    } catch (_) {
      // Si no se puede consultar, se intenta emitir de todos modos.
    }
    return null;
  }

  @override
  Stream<List<String>> scanServices() {
    StreamSubscription<BleDevice>? sub;
    late final StreamController<List<String>> controller;
    controller = StreamController<List<String>>(
      onListen: () async {
        sub = UniversalBle.scanStream.listen((d) => controller.add(d.services));
        try {
          // Sin filtro: el UUID cambia con cada código, así que se filtra
          // por prefijo en la app.
          // Android: solo anuncios "heredados" (legacy), que es lo que emite
          // el docente. Por defecto el paquete busca también los extendidos
          // (setLegacy(false)) y en celulares sin ese soporte la búsqueda
          // falla sin avisar. Baja latencia: encuentra la señal antes.
          await UniversalBle.startScan(
            platformConfig: PlatformConfig(
              android: AndroidOptions(
                legacy: true,
                scanMode: AndroidScanMode.lowLatency,
              ),
            ),
          );
        } catch (e) {
          controller.addError(SignalException(SignalProblem.failed, e));
        }
      },
      onCancel: () async {
        await sub?.cancel();
        try {
          await UniversalBle.stopScan();
        } catch (_) {}
      },
    );
    return controller.stream;
  }

  @override
  Future<void> startAdvertising(String uuid) async {
    // En Android el resultado llega después (onStartFailure), no como
    // excepción: se espera el estado para no mostrar "Emitiendo" en falso.
    final result = Completer<String?>();
    final stateSub = UniversalBlePeripheral.advertisingStateStream.listen((e) {
      if (result.isCompleted) return;
      if (e.state == PeripheralAdvertisingState.advertising) {
        result.complete(null);
      } else if (e.state == PeripheralAdvertisingState.error) {
        result.complete(e.error ?? 'error al emitir');
      }
    });
    try {
      // Sin nombre: así el anuncio cabe en 31 bytes (banderas + UUID).
      await UniversalBlePeripheral.startAdvertising(services: [uuid]);
      final error = await result.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () async {
          final s = await UniversalBlePeripheral.getAdvertisingState();
          return s == PeripheralAdvertisingState.error
              ? 'el Bluetooth no confirmó la emisión'
              : null;
        },
      );
      if (error != null) {
        debugPrint('BleClassSignalRadio: no se pudo emitir: $error');
        final unsupported = error.toLowerCase().contains('unsupported');
        throw SignalException(
          unsupported ? SignalProblem.unsupported : SignalProblem.failed,
          error,
        );
      }
    } on SignalException {
      rethrow;
    } on PlatformException catch (e) {
      final permission = '${e.code} ${e.message}'.toLowerCase().contains(
        'permission',
      );
      throw SignalException(
        permission ? SignalProblem.permissionDenied : SignalProblem.failed,
        e,
      );
    } catch (e) {
      final permission = '$e'.toLowerCase().contains('permission');
      throw SignalException(
        permission ? SignalProblem.permissionDenied : SignalProblem.failed,
        e,
      );
    } finally {
      await stateSub.cancel();
    }
  }

  @override
  Future<void> stopAdvertising() async {
    try {
      await UniversalBlePeripheral.stopAdvertising();
    } catch (_) {}
  }
}

/// Resultado de buscar la señal de una sesión.
class SignalScan {
  const SignalScan.found(String this.token) : problem = null;
  const SignalScan.problem(SignalProblem this.problem) : token = null;

  final String? token;
  final SignalProblem? problem;
}

/// Busca la señal de [sessionId] durante como máximo [timeout] y devuelve
/// el primer código válido que reciba.
Future<SignalScan> findClassSignal(
  ClassSignalRadio radio,
  String sessionId, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final problem = await radio.prepare(advertise: false);
  if (problem != null) return SignalScan.problem(problem);

  final done = Completer<SignalScan>();
  // Si en todo el tiempo no aparece ningún dispositivo (ni siquiera otros
  // celulares o audífonos), el sistema está bloqueando el escaneo.
  var sawAnyDevice = false;
  final sub = radio.scanServices().listen(
    (services) {
      sawAnyDevice = true;
      for (final s in services) {
        final token = ClassSignalCode.tokenFrom(s, sessionId);
        if (token != null && !done.isCompleted) {
          done.complete(SignalScan.found(token));
          return;
        }
      }
    },
    onError: (Object e) {
      if (done.isCompleted) return;
      done.complete(
        SignalScan.problem(
          e is SignalException ? e.problem : SignalProblem.failed,
        ),
      );
    },
  );
  final timer = Timer(timeout, () {
    if (!done.isCompleted) {
      done.complete(
        SignalScan.problem(
          sawAnyDevice ? SignalProblem.notFound : SignalProblem.scanBlocked,
        ),
      );
    }
  });
  try {
    return await done.future;
  } finally {
    timer.cancel();
    await sub.cancel();
  }
}

/// Estado de la emisión en el celular del docente.
enum EmitterStatus {
  idle,
  starting,
  emitting,

  /// Emite, pero no pudo guardar el último código (sin conexión). Los
  /// estudiantes no podrán registrarse hasta que se recupere.
  offline,

  /// El servidor rechazó guardar el código (`permission-denied`): las
  /// reglas de Firestore publicadas no lo permiten (p. ej. aún no incluyen
  /// `sessionBeacons`) o la sesión ya no está abierta. No es falta de red.
  rejected,
  bluetoothOff,
  permissionDenied,
  unsupported,
  failed,
  stopped,
}

/// Guarda el código vigente y el anterior en `sessionBeacons/{sessionId}`.
typedef PublishSignal = Future<void> Function(String current, String previous);

/// Emite la señal de una sesión y cambia el código cada
/// [ClassSignalCode.rotation]. Primero guarda el código nuevo y después lo
/// anuncia, para que ningún estudiante reciba un código que el servidor aún
/// no conoce.
class ClassSignalEmitter extends ChangeNotifier {
  ClassSignalEmitter({
    required this.sessionId,
    required this.publish,
    this.radio = const BleClassSignalRadio(),
    this.random,
  });

  final String sessionId;
  final PublishSignal publish;
  final ClassSignalRadio radio;

  /// Solo pruebas: generador de códigos predecible.
  final Random? random;

  EmitterStatus _status = EmitterStatus.idle;
  EmitterStatus get status => _status;

  /// Detalle técnico del último fallo del Bluetooth (para diagnosticar).
  String? get errorDetail => _errorDetail;
  String? _errorDetail;

  Timer? _timer;
  String? _current;
  bool _rotating = false;
  bool _disposed = false;
  int _run = 0; // invalida rotaciones de un arranque anterior

  bool get isActive =>
      _status == EmitterStatus.starting ||
      _status == EmitterStatus.emitting ||
      _status == EmitterStatus.offline;

  void _set(EmitterStatus s) {
    if (_disposed || _status == s) return;
    _status = s;
    notifyListeners();
  }

  Future<void> start() async {
    if (isActive) return;
    final run = ++_run;
    _set(EmitterStatus.starting);
    final problem = await radio.prepare(advertise: true);
    if (_disposed || run != _run) return;
    if (problem != null) {
      _set(_fromProblem(problem));
      return;
    }
    await _rotate(run);
    if (_disposed || run != _run || !isActive) return;
    _timer = Timer.periodic(ClassSignalCode.rotation, (_) => _rotate(run));
  }

  Future<void> _rotate(int run) async {
    if (_rotating || _disposed || run != _run) return;
    _rotating = true;
    try {
      final token = ClassSignalCode.newToken(random);
      try {
        await publish(token, _current ?? token);
      } catch (e) {
        debugPrint('ClassSignalEmitter: no se pudo guardar el código: $e');
        if (run != _run) return;
        if (_isPermissionDenied(e)) {
          // Reintentar cada 30 s no lo arregla: el docente usa "Reintentar".
          _fail(EmitterStatus.rejected);
        } else {
          // Se sigue anunciando el código anterior; se reintenta en la
          // siguiente rotación.
          _set(EmitterStatus.offline);
        }
        return;
      }
      if (_disposed || run != _run) return;
      _current = token;
      try {
        await radio.stopAdvertising();
        await radio.startAdvertising(ClassSignalCode.uuidFor(sessionId, token));
        if (run == _run) {
          _errorDetail = null;
          _set(EmitterStatus.emitting);
        }
      } on SignalException catch (e) {
        if (run == _run) {
          _errorDetail = e.detail?.toString();
          _fail(_fromProblem(e.problem));
        }
      }
    } finally {
      _rotating = false;
    }
  }

  void _fail(EmitterStatus s) {
    _timer?.cancel();
    _timer = null;
    _set(s);
  }

  /// Deja de emitir (la sesión terminó o se salió de la pantalla).
  Future<void> stop() async {
    _run++;
    _timer?.cancel();
    _timer = null;
    final wasActive = isActive || _current != null;
    _current = null;
    _set(EmitterStatus.stopped);
    if (wasActive) await radio.stopAdvertising();
  }

  /// Vuelve a intentar tras un problema (Bluetooth apagado, permiso…).
  Future<void> retry() async {
    await stop();
    await start();
  }

  static bool _isPermissionDenied(Object e) =>
      e is FirebaseException && e.code == 'permission-denied';

  static EmitterStatus _fromProblem(SignalProblem p) => switch (p) {
    SignalProblem.bluetoothOff => EmitterStatus.bluetoothOff,
    SignalProblem.permissionDenied => EmitterStatus.permissionDenied,
    SignalProblem.unsupported => EmitterStatus.unsupported,
    SignalProblem.notFound ||
    SignalProblem.scanBlocked ||
    SignalProblem.failed => EmitterStatus.failed,
  };

  @override
  void dispose() {
    _disposed = true;
    _run++;
    _timer?.cancel();
    radio.stopAdvertising();
    super.dispose();
  }
}

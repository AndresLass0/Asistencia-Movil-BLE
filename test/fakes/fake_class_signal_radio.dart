import 'dart:async';

import 'package:proyecto_asistencia/services/class_signal.dart';

/// Bluetooth falso: registra lo que se anuncia y deja inyectar anuncios
/// recibidos al escanear.
class FakeClassSignalRadio implements ClassSignalRadio {
  FakeClassSignalRadio({this.problem, this.failAdvertising});

  /// Resultado de [prepare] (null = listo).
  SignalProblem? problem;

  /// Si no es null, [startAdvertising] lanza este problema.
  SignalProblem? failAdvertising;

  /// UUID anunciados, en orden.
  final advertised = <String>[];
  int stops = 0;
  bool get advertising => _advertising;
  bool _advertising = false;

  final _scan = StreamController<List<String>>.broadcast();
  bool scanning = false;

  /// Simula recibir un anuncio con estos UUID de servicio.
  void receive(List<String> services) => _scan.add(services);

  @override
  Future<SignalProblem?> prepare({required bool advertise}) async => problem;

  @override
  Stream<List<String>> scanServices() {
    late final StreamController<List<String>> c;
    StreamSubscription<List<String>>? sub;
    c = StreamController<List<String>>(
      onListen: () {
        scanning = true;
        sub = _scan.stream.listen(c.add);
      },
      onCancel: () async {
        scanning = false;
        await sub?.cancel();
      },
    );
    return c.stream;
  }

  @override
  Future<void> startAdvertising(String uuid) async {
    final fail = failAdvertising;
    if (fail != null) throw SignalException(fail);
    advertised.add(uuid);
    _advertising = true;
  }

  @override
  Future<void> stopAdvertising() async {
    stops++;
    _advertising = false;
  }
}

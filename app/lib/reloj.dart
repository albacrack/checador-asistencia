import 'package:flutter/services.dart';

/// Lectura del reloj interno del teléfono (tiempo desde que se encendió),
/// que no cambia aunque el usuario modifique la fecha u hora del celular.
class LecturaReloj {
  final int transcurrido; // milisegundos desde que se encendió el teléfono
  final int arranques; // número de veces que se ha encendido (-1 si no se sabe)

  const LecturaReloj(this.transcurrido, this.arranques);
}

class RelojInterno {
  static const _canal = MethodChannel('checador/reloj');

  static Future<LecturaReloj?> leer() async {
    try {
      final m = await _canal.invokeMapMethod<String, dynamic>('leer');
      if (m == null) return null;
      return LecturaReloj(
        (m['transcurrido'] as num).toInt(),
        (m['arranques'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}

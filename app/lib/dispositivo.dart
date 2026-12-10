import 'package:device_info_plus/device_info_plus.dart';

class Dispositivo {
  static String? _cache;

  /// Marca y modelo del teléfono (para auditoría en la hoja de Registros).
  static Future<String> descripcion() async {
    if (_cache != null) return _cache!;
    try {
      final a = await DeviceInfoPlugin().androidInfo;
      _cache = '${a.manufacturer} ${a.model} (Android ${a.version.release})';
    } catch (_) {
      _cache = 'Desconocido';
    }
    return _cache!;
  }
}

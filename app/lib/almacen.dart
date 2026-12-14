import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'modelos.dart';

/// Guarda en el teléfono la sesión y los registros (enviados y pendientes).
/// Las lecturas y escrituras se hacen sin "await" entre ellas, así que no se
/// pisan aunque la sincronización y una checada nueva ocurran al mismo tiempo.
class Almacen {
  static const _kSesion = 'sesion';
  static const _kRegistros = 'registros';
  static const _kConfigApp = 'configApp';

  static Future<SharedPreferences> get _p => SharedPreferences.getInstance();

  // ---------- sesión ----------
  static Future<Sesion?> sesion() async {
    final s = (await _p).getString(_kSesion);
    if (s == null) return null;
    try {
      return Sesion.fromJson(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  static Future<void> guardarSesion(Sesion s) async =>
      (await _p).setString(_kSesion, jsonEncode(s.toJson()));

  static Future<void> borrarSesion() async => (await _p).remove(_kSesion);

  // ---------- configuración de la app (versión mínima) ----------
  static Future<ConfigApp> configApp() async {
    final s = (await _p).getString(_kConfigApp);
    if (s == null) return const ConfigApp();
    try {
      return ConfigApp.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return const ConfigApp();
    }
  }

  static Future<void> guardarConfigApp(dynamic j) async {
    if (j is! Map<String, dynamic>) return;
    await (await _p).setString(_kConfigApp, jsonEncode(ConfigApp.fromJson(j).toJson()));
  }

  // ---------- registros ----------
  static List<Registro> _leer(SharedPreferences p) {
    final s = p.getString(_kRegistros);
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => Registro.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _escribir(SharedPreferences p, List<Registro> l) =>
      p.setString(_kRegistros, jsonEncode(l.map((r) => r.toJson()).toList()));

  static Future<List<Registro>> registros() async {
    final l = _leer(await _p);
    l.sort((a, b) => a.capturadoEn.compareTo(b.capturadoEn));
    return l;
  }

  static Future<void> agregar(Registro r) async {
    final p = await _p;
    final l = _leer(p)..add(r);
    await _escribir(p, l);
  }

  static Future<void> actualizar(Registro r) async {
    final p = await _p;
    final l = _leer(p);
    final i = l.indexWhere((x) => x.id == r.id);
    if (i >= 0) {
      l[i] = r;
    } else {
      l.add(r);
    }
    await _escribir(p, l);
  }

  /// Agrega registros que vienen del servidor (p. ej. tras reinstalar la app).
  static Future<void> fusionarDelServidor(List<Registro> delServidor) async {
    final p = await _p;
    final l = _leer(p);
    final ids = l.map((e) => e.id).toSet();
    l.addAll(delServidor.where((r) => !ids.contains(r.id)));
    await _escribir(p, l);
  }

  /// Borra del teléfono los registros enviados con más de N días.
  static Future<void> limpiar() async {
    final p = await _p;
    final limite = DateTime.now()
        .subtract(const Duration(days: Config.diasHistorial))
        .millisecondsSinceEpoch;
    final l = _leer(p);
    final quedan = l
        .where((r) => r.pendiente || r.capturadoEn >= limite)
        .toList();
    if (quedan.length != l.length) await _escribir(p, quedan);
  }

  /// Al cerrar sesión: se quitan los registros ya enviados (los pendientes se conservan).
  static Future<void> borrarRegistrosEnviados() async {
    final p = await _p;
    await _escribir(p, _leer(p).where((r) => r.pendiente).toList());
  }

  static Future<int> pendientes() async =>
      _leer(await _p).where((r) => r.pendiente).length;

  // ---------- fotos ----------
  static Future<String> guardarFoto(String origen, String id) async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/fotos');
    if (!await dir.exists()) await dir.create(recursive: true);
    final destino = '${dir.path}/$id.jpg';
    await File(origen).copy(destino);
    return destino;
  }

  static Future<void> borrarFoto(String? ruta) async {
    if (ruta == null) return;
    try {
      final f = File(ruta);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

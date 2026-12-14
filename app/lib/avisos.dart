import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'modelos.dart';

/// Avisos en el celular a la hora de checar entrada y salida.
///
/// Se programan en el teléfono para los próximos días laborales del empleado
/// (no necesitan internet). Cada vez que se abre la app o se hace una checada
/// se vuelven a programar: si ya checó entrada (o salida) hoy, el aviso de hoy
/// se quita.
class Avisos {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _listo = false;
  static String? _ultimaFirma;

  /// Cuántos días hacia adelante se programan (por si no abre la app en días).
  static const _diasAdelante = 14;

  static const _detalle = NotificationDetails(
    android: AndroidNotificationDetails(
      'checadas',
      'Recordatorios de checada',
      channelDescription: 'Aviso a la hora de checar entrada y salida',
      importance: Importance.high,
      priority: Priority.high,
      icon: 'ic_notificacion',
    ),
  );

  static Future<void> _iniciar() async {
    if (_listo) return;
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('America/Mexico_City'));
    await _plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('ic_notificacion'),
    ));
    _listo = true;
  }

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  /// Pide permiso de notificaciones (Android 13 o más nuevo lo pregunta una vez).
  static Future<void> pedirPermiso() async {
    try {
      await _iniciar();
      await _android?.requestNotificationsPermission();
    } catch (_) {
      // sin permiso simplemente no hay avisos
    }
  }

  /// Programa los avisos según el horario y lo que ya checó hoy.
  static Future<void> programar(Horario h, List<Registro> hoy) async {
    final hechos = hoy.map((r) => r.tipo).toSet();
    final yaEntrada = hechos.contains('ENTRADA');
    final yaSalida = hechos.contains('SALIDA');
    final ahora = DateTime.now();
    final firma = '${h.entrada}|${h.salida}|${h.dias.join(',')}|'
        '${ahora.year}-${ahora.month}-${ahora.day}|$yaEntrada|$yaSalida';
    if (firma == _ultimaFirma) return; // nada cambió
    try {
      await _iniciar();
      await _plugin.cancelAll();
      if (!h.definido) {
        _ultimaFirma = firma;
        return;
      }
      final exactas = await _android?.canScheduleExactNotifications() ?? false;
      final modo = exactas
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;
      final tzAhora = tz.TZDateTime.now(tz.local);

      for (var i = 0; i < _diasAdelante; i++) {
        final dia = DateTime(tzAhora.year, tzAhora.month, tzAhora.day + i);
        if (!h.dias.contains(dia.weekday)) continue;
        final esHoy = i == 0;

        Future<void> uno(int tipo, String hora, String titulo, String texto) async {
          final p = hora.split(':');
          if (p.length < 2) return;
          final hh = int.tryParse(p[0]), mm = int.tryParse(p[1]);
          if (hh == null || mm == null) return;
          final cuando =
              tz.TZDateTime(tz.local, dia.year, dia.month, dia.day, hh, mm);
          if (!cuando.isAfter(tzAhora)) return;
          await _plugin.zonedSchedule(
            i * 10 + tipo,
            titulo,
            texto,
            cuando,
            _detalle,
            androidScheduleMode: modo,
          );
        }

        if (h.entrada.isNotEmpty && !(esHoy && yaEntrada)) {
          await uno(1, h.entrada, 'Hora de checar tu entrada',
              'Abre el Checador Amarás y registra tu entrada (${h.entrada}).');
        }
        if (h.salida.isNotEmpty && !(esHoy && yaSalida)) {
          await uno(2, h.salida, 'Hora de checar tu salida',
              'No olvides registrar tu salida en el Checador Amarás (${h.salida}).');
        }
      }
      _ultimaFirma = firma;
    } catch (_) {
      // si algo falla, la app sigue funcionando sin avisos
    }
  }

  /// Al cerrar sesión ya no deben llegar avisos.
  static Future<void> cancelarTodo() async {
    try {
      await _iniciar();
      await _plugin.cancelAll();
    } catch (_) {}
    _ultimaFirma = null;
  }
}

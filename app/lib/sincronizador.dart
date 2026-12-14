import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'almacen.dart';
import 'api.dart';
import 'config.dart';
import 'dispositivo.dart';
import 'modelos.dart';
import 'reloj.dart';

/// Envía al servidor los registros pendientes, en orden.
/// Si no hay señal se detiene y lo vuelve a intentar en la siguiente oportunidad
/// (al abrir la app, al recuperar señal o cada pocos minutos con la app abierta).
class Sincronizador extends ChangeNotifier {
  Sincronizador._();
  static final Sincronizador instancia = Sincronizador._();

  bool enviando = false;
  bool sesionInvalida = false;
  String? ultimoError;
  DateTime? ultimoEnvioOk;

  bool _repetir = false;

  Future<void> sincronizar() async {
    if (enviando) {
      _repetir = true; // llegó un registro nuevo mientras se enviaba
      return;
    }
    enviando = true;
    notifyListeners();
    try {
      do {
        _repetir = false;
        final ses = await Almacen.sesion();
        if (ses == null) return;
        final pendientes =
            (await Almacen.registros()).where((r) => r.pendiente).toList();
        ultimoError = null;
        for (final r in pendientes) {
          final ok = await _enviar(ses, r);
          if (!ok) {
            _repetir = false;
            break;
          }
        }
      } while (_repetir);
      await Almacen.limpiar();
    } finally {
      enviando = false;
      notifyListeners();
    }
  }

  /// Devuelve false si hay que dejar de intentar (sin señal o sesión inválida).
  Future<bool> _enviar(Sesion ses, Registro r) async {
    String foto;
    try {
      foto = base64Encode(await File(r.fotoPath!).readAsBytes());
    } catch (_) {
      r
        ..estado = EstadoRegistro.rechazado
        ..error = 'No se encontró la foto en el teléfono';
      await Almacen.actualizar(r);
      return true;
    }

    final reloj = await RelojInterno.leer();
    try {
      final resp = await Api.post({
        'accion': 'registro',
        'usuario': ses.usuario,
        'token': ses.token,
        'id': r.id,
        'tipo': r.tipo,
        'capturadoEn': r.capturadoEn,
        // reloj interno al tomar la foto y al enviar: el servidor calcula la hora real
        'relojCaptura': r.relojCaptura,
        'arranquesCaptura': r.arranquesCaptura,
        'relojEnvio': reloj?.transcurrido,
        'arranquesEnvio': reloj?.arranques,
        'vida': r.vida,
        'vidaDetalle': r.vidaDetalle,
        'lat': r.lat,
        'lng': r.lng,
        'precision': r.precision,
        'simulada': r.simulada,
        'offline': r.intentos > 0,
        'dispositivo': await Dispositivo.descripcion(),
        'version': Config.versionApp,
        'foto': foto,
      });
      r
        ..estado = EstadoRegistro.enviado
        ..error = null
        ..dentro = resp['dentro']?.toString() ?? r.dentro
        ..distancia = (resp['distancia'] is num)
            ? (resp['distancia'] as num).toDouble()
            : r.distancia;
      await Almacen.actualizar(r);
      await Almacen.borrarFoto(r.fotoPath);
      ultimoEnvioOk = DateTime.now();
      return true;
    } on ApiException catch (e) {
      r
        ..intentos += 1
        ..error = e.mensaje;
      ultimoError = e.mensaje;
      if (e.sesionInvalida) {
        sesionInvalida = true;
        await Almacen.actualizar(r);
        return false;
      }
      if (e.sinConexion) {
        await Almacen.actualizar(r);
        return false;
      }
      // El servidor lo rechazó por un dato inválido: no tiene caso reintentar.
      r.estado = EstadoRegistro.rechazado;
      await Almacen.actualizar(r);
      return true;
    }
  }
}

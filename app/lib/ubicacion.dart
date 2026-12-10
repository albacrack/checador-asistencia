import 'dart:async';

import 'package:geolocator/geolocator.dart';

import 'modelos.dart';

class UbicacionException implements Exception {
  final String mensaje;
  final bool abrirAjustesGps;
  final bool abrirAjustesApp;
  UbicacionException(this.mensaje,
      {this.abrirAjustesGps = false, this.abrirAjustesApp = false});
  @override
  String toString() => mensaje;
}

class Ubicacion {
  /// Revisa que el GPS esté prendido y que la app tenga permiso.
  static Future<void> asegurarPermiso() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw UbicacionException('Activa la ubicación (GPS) del teléfono para checar.',
          abrirAjustesGps: true);
    }
    var permiso = await Geolocator.checkPermission();
    if (permiso == LocationPermission.denied) {
      permiso = await Geolocator.requestPermission();
    }
    if (permiso == LocationPermission.denied) {
      throw UbicacionException('La app necesita permiso de ubicación para checar.');
    }
    if (permiso == LocationPermission.deniedForever) {
      throw UbicacionException(
          'El permiso de ubicación está bloqueado. Actívalo en los ajustes de la app.',
          abrirAjustesApp: true);
    }
  }

  /// Ubicación actual. Funciona sin internet (sólo usa el GPS).
  static Future<Position> obtener() async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 30),
        ),
      );
    } on TimeoutException {
      final ultima = await Geolocator.getLastKnownPosition();
      if (ultima != null &&
          DateTime.now().difference(ultima.timestamp).inMinutes < 15) {
        return ultima;
      }
      throw UbicacionException(
          'No se pudo obtener la ubicación. Sal a un lugar abierto e intenta de nuevo.');
    } catch (e) {
      if (e is UbicacionException) rethrow;
      throw UbicacionException('No se pudo obtener la ubicación: $e');
    }
  }

  /// Distancia en metros al sitio asignado (null si el sitio no tiene coordenadas).
  static double? distanciaAlSitio(Position p, Sitio s) {
    if (!s.tieneCoordenadas) return null;
    return Geolocator.distanceBetween(p.latitude, p.longitude, s.lat!, s.lng!);
  }
}

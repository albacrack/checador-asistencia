import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';

class ApiException implements Exception {
  final String mensaje;

  /// true = no hubo conexión o el servidor no respondió bien: se reintenta después.
  final bool sinConexion;

  /// true = el token ya no sirve: hay que volver a iniciar sesión.
  final bool sesionInvalida;

  ApiException(this.mensaje,
      {this.sinConexion = false, this.sesionInvalida = false});

  @override
  String toString() => mensaje;
}

class Api {
  /// Envía una petición a la aplicación web de Apps Script.
  /// Apps Script responde con una redirección 302 a googleusercontent.com,
  /// que se sigue con GET para leer la respuesta.
  static Future<Map<String, dynamic>> post(
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (Config.apiUrl.isEmpty) {
      throw ApiException('La app no tiene configurada la dirección del servidor');
    }
    final client = http.Client();
    try {
      final req = http.Request('POST', Uri.parse(Config.apiUrl))
        ..followRedirects = false
        ..headers['Content-Type'] = 'text/plain; charset=utf-8'
        ..body = jsonEncode(body);
      var resp =
          await http.Response.fromStream(await client.send(req).timeout(timeout));

      var saltos = 0;
      while (resp.isRedirect || (resp.statusCode >= 300 && resp.statusCode < 400)) {
        final destino = resp.headers['location'];
        if (destino == null || saltos++ > 5) break;
        resp = await client.get(Uri.parse(destino)).timeout(timeout);
      }

      if (resp.statusCode != 200) {
        throw ApiException('El servidor respondió con error ${resp.statusCode}',
            sinConexion: true);
      }
      final dynamic data = jsonDecode(utf8.decode(resp.bodyBytes));
      if (data is! Map<String, dynamic>) {
        throw ApiException('Respuesta inválida del servidor', sinConexion: true);
      }
      if (data['ok'] != true) {
        throw ApiException(
          (data['error'] ?? 'Error desconocido').toString(),
          sesionInvalida: data['sesionInvalida'] == true,
        );
      }
      return data;
    } on ApiException {
      rethrow;
    } on FormatException {
      throw ApiException(
          'Respuesta inválida del servidor (revisa que la implementación sea pública)',
          sinConexion: true);
    } catch (_) {
      throw ApiException('Sin conexión con el servidor', sinConexion: true);
    } finally {
      client.close();
    }
  }
}

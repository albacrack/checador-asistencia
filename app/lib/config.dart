/// Configuración general de la app.
class Config {
  /// URL de la aplicación web de Google Apps Script (termina en /exec).
  /// Se puede sobreescribir al compilar con --dart-define=API_URL=...
  static const String apiUrl = String.fromEnvironment(
    'API_URL',
    defaultValue: '',
  );

  static const String versionApp = '1.3.0';

  /// Días que se conservan en el teléfono los registros ya enviados.
  static const int diasHistorial = 7;
}

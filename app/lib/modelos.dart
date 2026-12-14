/// Tipos de checada (la clave es la que entiende el servidor).
const Map<String, String> tiposEtiqueta = {
  'ENTRADA': 'Entrada',
  'SALIDA_COMIDA': 'Salida a comer',
  'REGRESO_COMIDA': 'Regreso de comer',
  'SALIDA': 'Salida',
};

double? _num(dynamic v) {
  if (v == null || v == '') return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

class Sitio {
  final String nombre;
  final double? lat;
  final double? lng;
  final double radio;

  const Sitio({required this.nombre, this.lat, this.lng, this.radio = 150});

  bool get tieneCoordenadas => lat != null && lng != null;

  factory Sitio.fromJson(Map<String, dynamic>? j) => Sitio(
        nombre: (j?['nombre'] ?? 'Sin sitio').toString(),
        lat: _num(j?['lat']),
        lng: _num(j?['lng']),
        radio: _num(j?['radio']) ?? 150,
      );

  Map<String, dynamic> toJson() =>
      {'nombre': nombre, 'lat': lat, 'lng': lng, 'radio': radio};
}

/// Horario del empleado (lo captura RH en la hoja Usuarios).
class Horario {
  final String entrada; // 'HH:mm' o ''
  final String salida; // 'HH:mm' o ''
  final List<int> dias; // 1 = lunes … 7 = domingo (igual que DateTime.weekday)
  final String diasTexto;

  const Horario({
    this.entrada = '',
    this.salida = '',
    this.dias = const [1, 2, 3, 4, 5, 6, 7],
    this.diasTexto = '',
  });

  bool get definido => entrada.isNotEmpty || salida.isNotEmpty;

  factory Horario.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const Horario();
    final dias = (j['dias'] as List? ?? [])
        .map((e) => int.tryParse(e.toString()) ?? 0)
        .where((d) => d >= 1 && d <= 7)
        .toList();
    return Horario(
      entrada: (j['entrada'] ?? '').toString(),
      salida: (j['salida'] ?? '').toString(),
      dias: dias.isEmpty ? const [1, 2, 3, 4, 5, 6, 7] : dias,
      diasTexto: (j['diasTexto'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() =>
      {'entrada': entrada, 'salida': salida, 'dias': dias, 'diasTexto': diasTexto};

  /// Texto para mostrar, p. ej. "08:00 – 17:00 · L-V".
  String get descripcion {
    final horas = '${entrada.isEmpty ? '?' : entrada} – ${salida.isEmpty ? '?' : salida}';
    return diasTexto.isEmpty ? horas : '$horas · $diasTexto';
  }
}

class Sesion {
  final String usuario;
  final String token;
  final String nombre;
  final Sitio sitio;
  final Horario horario;

  const Sesion({
    required this.usuario,
    required this.token,
    required this.nombre,
    required this.sitio,
    this.horario = const Horario(),
  });

  factory Sesion.fromJson(Map<String, dynamic> j) => Sesion(
        usuario: j['usuario'].toString(),
        token: j['token'].toString(),
        nombre: (j['nombre'] ?? j['usuario']).toString(),
        sitio: Sitio.fromJson(j['sitio'] as Map<String, dynamic>?),
        horario: Horario.fromJson(j['horario'] as Map<String, dynamic>?),
      );

  Map<String, dynamic> toJson() => {
        'usuario': usuario,
        'token': token,
        'nombre': nombre,
        'sitio': sitio.toJson(),
        'horario': horario.toJson(),
      };

  Sesion conDatos(String nombre, Sitio sitio, Horario horario) => Sesion(
      usuario: usuario, token: token, nombre: nombre, sitio: sitio, horario: horario);
}

/// Estado de un registro en el teléfono.
class EstadoRegistro {
  static const pendiente = 'pendiente';
  static const enviado = 'enviado';
  static const rechazado = 'rechazado';
}

class Registro {
  final String id;
  final String tipo;
  final int capturadoEn; // milisegundos (hora del teléfono al tomar la foto)
  final double? lat;
  final double? lng;
  final double? precision;
  final bool simulada;
  final String? fotoPath;
  final int? relojCaptura; // reloj interno del teléfono al tomar la foto (ms)
  final int? arranquesCaptura; // veces que se ha encendido el teléfono
  final String? vida; // prueba de vida: ok / fallida / no_disponible
  final String? vidaDetalle;
  String estado;
  int intentos;
  String? error;
  String? dentro; // 'Sí' / 'No' / ... (respuesta del servidor)
  double? distancia;

  Registro({
    required this.id,
    required this.tipo,
    required this.capturadoEn,
    this.lat,
    this.lng,
    this.precision,
    this.simulada = false,
    this.fotoPath,
    this.relojCaptura,
    this.arranquesCaptura,
    this.vida,
    this.vidaDetalle,
    this.estado = EstadoRegistro.pendiente,
    this.intentos = 0,
    this.error,
    this.dentro,
    this.distancia,
  });

  DateTime get fecha => DateTime.fromMillisecondsSinceEpoch(capturadoEn);
  String get etiqueta => tiposEtiqueta[tipo] ?? tipo;
  bool get pendiente => estado == EstadoRegistro.pendiente;

  factory Registro.fromJson(Map<String, dynamic> j) => Registro(
        id: j['id'],
        tipo: j['tipo'],
        capturadoEn: j['capturadoEn'],
        lat: _num(j['lat']),
        lng: _num(j['lng']),
        precision: _num(j['precision']),
        simulada: j['simulada'] == true,
        fotoPath: j['fotoPath'],
        relojCaptura: (j['relojCaptura'] as num?)?.toInt(),
        arranquesCaptura: (j['arranquesCaptura'] as num?)?.toInt(),
        vida: j['vida'] as String?,
        vidaDetalle: j['vidaDetalle'] as String?,
        estado: j['estado'] ?? EstadoRegistro.pendiente,
        intentos: j['intentos'] ?? 0,
        error: j['error'],
        dentro: j['dentro'],
        distancia: _num(j['distancia']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'tipo': tipo,
        'capturadoEn': capturadoEn,
        'lat': lat,
        'lng': lng,
        'precision': precision,
        'simulada': simulada,
        'fotoPath': fotoPath,
        'relojCaptura': relojCaptura,
        'arranquesCaptura': arranquesCaptura,
        'vida': vida,
        'vidaDetalle': vidaDetalle,
        'estado': estado,
        'intentos': intentos,
        'error': error,
        'dentro': dentro,
        'distancia': distancia,
      };
}

/// Datos de la hoja Configuración: versión mínima de la app y dónde descargarla.
class ConfigApp {
  final String versionMinima;
  final String enlace;

  const ConfigApp({this.versionMinima = '', this.enlace = ''});

  factory ConfigApp.fromJson(Map<String, dynamic>? j) => ConfigApp(
        versionMinima: (j?['versionMinima'] ?? '').toString().trim(),
        enlace: (j?['enlace'] ?? '').toString().trim(),
      );

  Map<String, dynamic> toJson() => {'versionMinima': versionMinima, 'enlace': enlace};

  /// true si la versión instalada es más vieja que la mínima.
  bool desactualizada(String versionInstalada) =>
      versionMinima.isNotEmpty && compararVersiones(versionInstalada, versionMinima) < 0;
}

/// Compara '1.2.0' con '1.10.1': negativo si a < b, 0 si iguales, positivo si a > b.
int compararVersiones(String a, String b) {
  List<int> partes(String v) =>
      v.split(RegExp(r'[.+\-]')).map((p) => int.tryParse(p.trim()) ?? 0).toList();
  final pa = partes(a), pb = partes(b);
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x - y;
  }
  return 0;
}

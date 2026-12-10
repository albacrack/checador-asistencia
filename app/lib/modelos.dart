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

class Sesion {
  final String usuario;
  final String token;
  final String nombre;
  final Sitio sitio;

  const Sesion({
    required this.usuario,
    required this.token,
    required this.nombre,
    required this.sitio,
  });

  factory Sesion.fromJson(Map<String, dynamic> j) => Sesion(
        usuario: j['usuario'].toString(),
        token: j['token'].toString(),
        nombre: (j['nombre'] ?? j['usuario']).toString(),
        sitio: Sitio.fromJson(j['sitio'] as Map<String, dynamic>?),
      );

  Map<String, dynamic> toJson() => {
        'usuario': usuario,
        'token': token,
        'nombre': nombre,
        'sitio': sitio.toJson(),
      };

  Sesion conSitio(String nombre, Sitio sitio) =>
      Sesion(usuario: usuario, token: token, nombre: nombre, sitio: sitio);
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
        'estado': estado,
        'intentos': intentos,
        'error': error,
        'dentro': dentro,
        'distancia': distancia,
      };
}

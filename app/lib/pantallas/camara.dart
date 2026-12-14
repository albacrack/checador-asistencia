import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:material_ui/material_ui.dart';

import '../tema.dart';

/// Resultado de la prueba de vida.
class PruebaVida {
  static const ok = 'ok'; // completó los retos
  static const fallida = 'fallida'; // tomó la foto sin completar los retos
  static const noDisponible = 'no_disponible'; // el teléfono no pudo hacer la prueba
}

class ResultadoCamara {
  final String? fotoPath; // null = no se pudo usar la cámara de la app
  final String vida;
  final String detalle;

  const ResultadoCamara({this.fotoPath, required this.vida, this.detalle = ''});
}

enum _Reto { parpadear, girar, sonreir }

/// Cámara frontal con "prueba de vida": antes de tomar la foto, la persona
/// debe hacer dos acciones al azar (parpadear, girar la cabeza o sonreír).
/// Así se evita checar con una foto impresa o la foto de otra persona en pantalla.
class PantallaCamara extends StatefulWidget {
  const PantallaCamara({super.key});

  @override
  State<PantallaCamara> createState() => _PantallaCamaraState();
}

class _PantallaCamaraState extends State<PantallaCamara> {
  static const _tiempoParaOmitir = Duration(seconds: 40);

  CameraController? _ctrl;
  CameraDescription? _camara;
  final _detector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true, // ojos abiertos y sonrisa
      enableTracking: true, // que sea la misma cara todo el tiempo
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: 0.15,
    ),
  );

  // Diagnóstico y autocorrección (orientación / formato de imagen)
  ImageFormatGroup _formatoPedido = ImageFormatGroup.nv21;
  int _cuadros = 0; // cuadros analizados
  int _errores = 0; // cuadros que fallaron al analizar
  int _erroresSeguidos = 0;
  String _ultimoError = '';
  String _infoImagen = '';
  int _carasUltimo = 0;
  bool _caraVistaAlgunaVez = false;
  List<int> _rotaciones = const [270];
  int _iRotacion = 0;
  int _cuadrosSinCara = 0;
  bool _reiniciando = false;

  late final List<_Reto> _retos;
  int _paso = 0; // índice del reto actual; == _retos.length cuando terminó
  int? _caraId;
  bool _procesando = false;
  bool _tomando = false;
  bool _puedeOmitir = false;
  String _aviso = 'Coloca tu cara dentro del círculo';
  Timer? _temporizador;

  // estado de cada reto
  bool _ojosAbiertosVistos = false;
  bool _giroVisto = false;
  bool _seriedadVista = false;

  @override
  void initState() {
    super.initState();
    final todos = [..._Reto.values]..shuffle(Random());
    _retos = todos.take(2).toList();
    _temporizador = Timer(_tiempoParaOmitir, () {
      if (mounted) setState(() => _puedeOmitir = true);
    });
    _iniciar();
  }

  @override
  void dispose() {
    _temporizador?.cancel();
    final c = _ctrl;
    _ctrl = null;
    if (c != null) {
      if (c.value.isStreamingImages) {
        c.stopImageStream().catchError((_) {}).whenComplete(c.dispose);
      } else {
        c.dispose();
      }
    }
    _detector.close();
    super.dispose();
  }

  Future<void> _iniciar() async {
    try {
      final camaras = await availableCameras();
      final frontal = camaras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
          orElse: () => camaras.first);
      final ctrl = CameraController(
        frontal,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: _formatoPedido,
      );
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      _camara = frontal;
      // Primero la orientación que reporta el sensor; si no aparece ninguna cara,
      // se prueban las demás (hay teléfonos que reportan mal la orientación).
      final base = frontal.sensorOrientation;
      _rotaciones = [base, (base + 180) % 360, (base + 90) % 360, (base + 270) % 360];
      _iRotacion = 0;
      setState(() => _ctrl = ctrl);
      await ctrl.startImageStream(_analizar);
    } on CameraException catch (e) {
      _salirSinCamara('No se pudo abrir la cámara (${e.code})');
    } catch (e) {
      _salirSinCamara('No se pudo abrir la cámara');
    }
  }

  void _salirSinCamara(String detalle) {
    if (!mounted) return;
    Navigator.of(context).pop(ResultadoCamara(vida: PruebaVida.noDisponible, detalle: detalle));
  }

  // ------------------------------------------------------------ análisis

  Future<void> _analizar(CameraImage imagen) async {
    if (_procesando || _tomando || _reiniciando || !mounted) return;
    _procesando = true;
    try {
      _infoImagen = '${imagen.width}x${imagen.height} '
          '${imagen.format.group.name}/${imagen.format.raw} '
          '${imagen.planes.length}pl rot ${_rotaciones[_iRotacion]}';
      final entrada = _convertir(imagen);
      if (entrada == null) {
        _registrarError('formato no soportado');
        return;
      }
      final caras = await _detector.processImage(entrada);
      if (!mounted) return;
      _cuadros++;
      _erroresSeguidos = 0;
      _carasUltimo = caras.length;
      if (caras.isNotEmpty) {
        _caraVistaAlgunaVez = true; // la orientación actual es la correcta
        _cuadrosSinCara = 0;
      } else if (!_caraVistaAlgunaVez && ++_cuadrosSinCara >= 20) {
        // ~20 cuadros sin ninguna cara: probar otra orientación
        _cuadrosSinCara = 0;
        _iRotacion = (_iRotacion + 1) % _rotaciones.length;
      }
      _evaluar(caras);
    } catch (e) {
      _registrarError(e.toString());
    } finally {
      _procesando = false;
    }
  }

  void _registrarError(String texto) {
    _errores++;
    _erroresSeguidos++;
    _ultimoError = texto.length > 80 ? texto.substring(0, 80) : texto;
    if (mounted) setState(() {});
    // Si el formato NV21 falla siempre en este teléfono, se reabre la cámara en YUV420
    if (_erroresSeguidos >= 10 && _formatoPedido == ImageFormatGroup.nv21) {
      _cambiarFormato();
    }
  }

  Future<void> _cambiarFormato() async {
    _reiniciando = true;
    _formatoPedido = ImageFormatGroup.yuv420;
    _erroresSeguidos = 0;
    final viejo = _ctrl;
    if (mounted) setState(() => _ctrl = null);
    try {
      if (viejo != null) {
        if (viejo.value.isStreamingImages) await viejo.stopImageStream();
        await viejo.dispose();
      }
    } catch (_) {}
    _reiniciando = false;
    if (mounted) await _iniciar();
  }

  InputImage? _convertir(CameraImage imagen) {
    final camara = _camara;
    if (camara == null) return null;
    final rotacion = InputImageRotationValue.fromRawValue(_rotaciones[_iRotacion]);
    if (rotacion == null) return null;
    final Uint8List bytes;
    final int bytesPorRenglon;
    if (imagen.planes.length == 1) {
      // NV21 (lo normal pidiendo ImageFormatGroup.nv21)
      bytes = imagen.planes.first.bytes;
      bytesPorRenglon = imagen.planes.first.bytesPerRow;
    } else if (imagen.planes.length == 3) {
      // Algunos teléfonos entregan YUV_420_888 en 3 planos: se convierte a NV21
      bytes = _yuvANv21(imagen);
      bytesPorRenglon = imagen.width;
    } else {
      return null;
    }
    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(imagen.width.toDouble(), imagen.height.toDouble()),
        rotation: rotacion,
        format: InputImageFormat.nv21,
        bytesPerRow: bytesPorRenglon,
      ),
    );
  }

  /// YUV_420_888 (planos Y, U, V con sus propios pasos) → NV21 (Y seguido de V/U intercalados).
  Uint8List _yuvANv21(CameraImage imagen) {
    final ancho = imagen.width, alto = imagen.height;
    final y = imagen.planes[0], u = imagen.planes[1], v = imagen.planes[2];
    final salida = Uint8List(ancho * alto + 2 * (ancho ~/ 2) * (alto ~/ 2));
    var k = 0;
    for (var fila = 0; fila < alto; fila++) {
      final inicio = fila * y.bytesPerRow;
      salida.setRange(k, k + ancho, y.bytes, inicio);
      k += ancho;
    }
    final pasoU = u.bytesPerPixel ?? 1, pasoV = v.bytesPerPixel ?? 1;
    for (var fila = 0; fila < alto ~/ 2; fila++) {
      for (var col = 0; col < ancho ~/ 2; col++) {
        final iv = fila * v.bytesPerRow + col * pasoV;
        final iu = fila * u.bytesPerRow + col * pasoU;
        salida[k++] = iv < v.bytes.length ? v.bytes[iv] : 128;
        salida[k++] = iu < u.bytes.length ? u.bytes[iu] : 128;
      }
    }
    return salida;
  }

  void _evaluar(List<Face> caras) {
    if (caras.isEmpty) {
      _setAviso('Coloca tu cara dentro del círculo');
      return;
    }
    if (caras.length > 1) {
      _setAviso('Solo debe aparecer una persona');
      return;
    }
    final cara = caras.first;

    // Si cambia la cara (otra persona o se perdió de vista), se empieza de nuevo
    if (_caraId != null && cara.trackingId != null && cara.trackingId != _caraId) {
      _reiniciar();
    }
    _caraId ??= cara.trackingId;

    final ojoIzq = cara.leftEyeOpenProbability;
    final ojoDer = cara.rightEyeOpenProbability;
    final sonrisa = cara.smilingProbability;
    final giro = cara.headEulerAngleY ?? 0;

    if (_paso >= _retos.length) {
      // Retos completos: foto con la cara de frente
      if (giro.abs() < 12) {
        _tomarFoto(PruebaVida.ok, 'Retos: ${_retos.map(_nombre).join(', ')}');
      } else {
        _setAviso('Mira de frente a la cámara');
      }
      return;
    }

    var cumplido = false;
    switch (_retos[_paso]) {
      case _Reto.parpadear:
        if (ojoIzq == null || ojoDer == null) break;
        if (ojoIzq > 0.7 && ojoDer > 0.7) _ojosAbiertosVistos = true;
        if (_ojosAbiertosVistos && ojoIzq < 0.2 && ojoDer < 0.2) cumplido = true;
      case _Reto.girar:
        if (giro.abs() > 25) _giroVisto = true;
        if (_giroVisto && giro.abs() < 10) cumplido = true; // giró y regresó al frente
      case _Reto.sonreir:
        if (sonrisa == null) break;
        if (sonrisa < 0.3) _seriedadVista = true;
        if (_seriedadVista && sonrisa > 0.8) cumplido = true;
    }

    if (cumplido) {
      setState(() => _paso++);
      _aviso = '';
    } else {
      _setAviso(_instruccion(_retos[_paso]));
    }
  }

  void _reiniciar() {
    setState(() {
      _paso = 0;
      _caraId = null;
      _ojosAbiertosVistos = false;
      _giroVisto = false;
      _seriedadVista = false;
    });
  }

  void _setAviso(String texto) {
    if (texto != _aviso) setState(() => _aviso = texto);
  }

  String _instruccion(_Reto r) => switch (r) {
        _Reto.parpadear => 'Parpadea',
        _Reto.girar => 'Gira la cabeza hacia un lado y regresa al frente',
        _Reto.sonreir => 'Sonríe',
      };

  String _nombre(_Reto r) => switch (r) {
        _Reto.parpadear => 'parpadear',
        _Reto.girar => 'girar la cabeza',
        _Reto.sonreir => 'sonreír',
      };

  // ------------------------------------------------------------ foto

  Future<void> _tomarFoto(String vida, String detalle) async {
    final ctrl = _ctrl;
    if (ctrl == null || _tomando) return;
    setState(() => _tomando = true);
    try {
      if (ctrl.value.isStreamingImages) await ctrl.stopImageStream();
      final foto = await ctrl.takePicture();
      if (!mounted) return;
      Navigator.of(context).pop(ResultadoCamara(fotoPath: foto.path, vida: vida, detalle: detalle));
    } catch (_) {
      _salirSinCamara('No se pudo tomar la foto');
    }
  }

  Future<void> _omitir() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tomar foto sin verificación'),
        content: const Text(
            'Tu checada se registrará, pero quedará marcada como "sin prueba de vida" '
            'para revisión de Recursos Humanos.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Seguir intentando')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Tomar foto')),
        ],
      ),
    );
    if (ok == true) {
      await _tomarFoto(PruebaVida.fallida,
          'Completó ${min(_paso, _retos.length)} de ${_retos.length} retos');
    }
  }

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final ctrl = _ctrl;
    final terminado = _paso >= _retos.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Marca.crema,
        title: const Text('VERIFICACIÓN', style: TextStyle(color: Marca.crema)),
      ),
      body: ctrl == null || !ctrl.value.isInitialized
          ? const Center(child: CircularProgressIndicator(color: Marca.crema))
          : Column(children: [
              // Instrucción
              Container(
                width: double.infinity,
                color: Marca.cafe,
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                child: Text(
                  _tomando
                      ? 'Tomando foto…'
                      : terminado
                          ? 'Listo. Mira de frente a la cámara'
                          : (_aviso.isEmpty ? _instruccion(_retos[_paso]) : _aviso),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Marca.crema, fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              // Avance de los retos
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _retos.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Chip(
                          avatar: Icon(
                            i < _paso ? Icons.check_circle : Icons.radio_button_unchecked,
                            color: i < _paso ? Marca.verde : Marca.cafe,
                            size: 18,
                          ),
                          label: Text(_nombre(_retos[i])),
                          backgroundColor: Marca.cremaClaro,
                        ),
                      ),
                  ],
                ),
              ),
              // Vista de la cámara con guía circular
              Expanded(
                child: Center(
                  child: Stack(alignment: Alignment.center, children: [
                    CameraPreview(ctrl),
                    IgnorePointer(
                      child: Container(
                        width: 240,
                        height: 300,
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.all(Radius.elliptical(120, 150)),
                          border: Border.all(
                              color: terminado ? Marca.verde : Marca.crema, width: 4),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              // Línea de diagnóstico (para soporte técnico)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'cuadros $_cuadros · caras $_carasUltimo · errores $_errores · $_infoImagen'
                  '${_ultimoError.isEmpty ? '' : '\n$_ultimoError'}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 10),
                ),
              ),
              if (_puedeOmitir && !_tomando)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                        foregroundColor: Marca.crema,
                        side: const BorderSide(color: Marca.crema)),
                    onPressed: _omitir,
                    child: const Text('NO PUEDO COMPLETARLO'),
                  ),
                )
              else
                const SizedBox(height: 20),
            ]),
    );
  }
}

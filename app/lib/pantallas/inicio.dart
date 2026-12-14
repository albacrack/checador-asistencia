import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../almacen.dart';
import '../api.dart';
import '../avisos.dart';
import '../config.dart';
import '../modelos.dart';
import '../reloj.dart';
import '../sincronizador.dart';
import '../tema.dart';
import '../ubicacion.dart';
import 'camara.dart';
import 'confirmar.dart';
import 'login.dart';

class PantallaInicio extends StatefulWidget {
  const PantallaInicio({super.key});

  @override
  State<PantallaInicio> createState() => _PantallaInicioState();
}

class _PantallaInicioState extends State<PantallaInicio>
    with WidgetsBindingObserver {
  final _sync = Sincronizador.instancia;
  Sesion? _sesion;
  ConfigApp _configApp = const ConfigApp();
  List<Registro> _hoy = [];
  int _pendientes = 0;
  bool _procesando = false;
  bool _avisoSesionMostrado = false;
  Timer? _reloj;
  Timer? _timerSync;
  StreamSubscription<List<ConnectivityResult>>? _conexion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync.addListener(_alCambiarSync);
    _reloj = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
    _timerSync = Timer.periodic(const Duration(minutes: 3), (_) => _sincronizar());
    _conexion = Connectivity().onConnectivityChanged.listen((r) {
      if (!r.contains(ConnectivityResult.none)) _sincronizar();
    });
    _cargar().then((_) async {
      await Avisos.pedirPermiso();
      await _sincronizar();
      await _refrescarDelServidor();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sync.removeListener(_alCambiarSync);
    _reloj?.cancel();
    _timerSync?.cancel();
    _conexion?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _cargar();
      _sincronizar();
    }
  }

  // ---------------------------------------------------------------- datos

  Future<void> _cargar() async {
    final ses = await Almacen.sesion();
    final regs = await Almacen.registros();
    final conf = await Almacen.configApp();
    final ahora = DateTime.now();
    final hoy = regs.where((r) {
      final f = r.fecha;
      return f.year == ahora.year && f.month == ahora.month && f.day == ahora.day;
    }).toList();
    if (!mounted) return;
    setState(() {
      _sesion = ses;
      _configApp = conf;
      _hoy = hoy;
      _pendientes = regs.where((r) => r.pendiente).length;
    });
    if (ses != null) await Avisos.programar(ses.horario, hoy);
  }

  Future<void> _sincronizar() async {
    await _sync.sincronizar();
    await _cargar();
  }

  void _alCambiarSync() {
    _cargar();
    if (_sync.sesionInvalida && !_avisoSesionMostrado && mounted) {
      _avisoSesionMostrado = true;
      _sync.sesionInvalida = false;
      _irALogin('Tu sesión ya no es válida (¿cambió tu contraseña?). '
          'Vuelve a entrar; tus registros guardados se enviarán después.');
    }
  }

  /// Trae nombre, sitio y checadas de hoy del servidor (útil si se reinstaló la app).
  Future<void> _refrescarDelServidor() async {
    final ses = _sesion;
    if (ses == null) return;
    try {
      final r = await Api.post(
          {'accion': 'estado', 'usuario': ses.usuario, 'token': ses.token},
          timeout: const Duration(seconds: 30));
      await Almacen.guardarSesion(ses.conDatos(
          (r['nombre'] ?? ses.nombre).toString(),
          Sitio.fromJson(r['sitio'] as Map<String, dynamic>?),
          r['horario'] is Map<String, dynamic>
              ? Horario.fromJson(r['horario'] as Map<String, dynamic>)
              : ses.horario));
      await Almacen.guardarConfigApp(r['app']);
      final hoy = r['hoy'].toString();
      final delServidor = (r['registros'] as List? ?? []).map((e) {
        final m = e as Map<String, dynamic>;
        final f = DateTime.tryParse('${hoy}T${m['hora']}') ?? DateTime.now();
        return Registro(
          id: m['id'].toString(),
          tipo: m['tipo'].toString(),
          capturadoEn: f.millisecondsSinceEpoch,
          estado: EstadoRegistro.enviado,
          dentro: m['dentro']?.toString(),
        );
      }).toList();
      await Almacen.fusionarDelServidor(delServidor);
      await _cargar();
    } on ApiException catch (e) {
      if (e.sesionInvalida) {
        _sync.sesionInvalida = true;
        _alCambiarSync();
      }
    }
  }

  // ---------------------------------------------------------------- checar

  /// Qué botones mostrar según la última checada del día.
  ({String? principal, String? secundario}) _siguientes() {
    final ultimo = _hoy.isEmpty ? null : _hoy.last.tipo;
    final yaComio = _hoy.any((r) => r.tipo == 'SALIDA_COMIDA');
    switch (ultimo) {
      case null:
        return (principal: 'ENTRADA', secundario: null);
      case 'ENTRADA':
        return (principal: 'SALIDA', secundario: yaComio ? null : 'SALIDA_COMIDA');
      case 'SALIDA_COMIDA':
        return (principal: 'REGRESO_COMIDA', secundario: 'SALIDA');
      case 'REGRESO_COMIDA':
        return (principal: 'SALIDA', secundario: null);
      default: // SALIDA: jornada terminada
        return (principal: null, secundario: null);
    }
  }

  Future<void> _checar(String tipo) async {
    final ses = _sesion;
    if (_procesando || ses == null) return;
    setState(() => _procesando = true);
    try {
      // 1) Permiso de ubicación
      try {
        await Ubicacion.asegurarPermiso();
      } on UbicacionException catch (e) {
        await _mostrarErrorUbicacion(e);
        return;
      }

      // 2) Se empieza a buscar la ubicación mientras se toma la foto
      Future<Object> buscar() =>
          Ubicacion.obtener().then<Object>((p) => p, onError: (Object e) => e);
      var busqueda = buscar();

      // Foto con prueba de vida (cámara dentro de la app)
      if (!mounted) return;
      final camara = await Navigator.of(context).push<ResultadoCamara>(
          MaterialPageRoute(builder: (_) => const PantallaCamara()));
      if (camara == null) return; // canceló
      var vida = camara.vida;
      var vidaDetalle = camara.detalle;
      String? rutaFoto = camara.fotoPath;
      if (rutaFoto == null) {
        // El teléfono no pudo usar la cámara de la app: se usa la cámara normal
        final alterna = await ImagePicker().pickImage(
          source: ImageSource.camera,
          preferredCameraDevice: CameraDevice.front,
          maxWidth: 960,
          maxHeight: 960,
          imageQuality: 65,
        );
        if (alterna == null) return;
        rutaFoto = alterna.path;
        vida = PruebaVida.noDisponible;
      }
      final foto = XFile(rutaFoto);
      final capturado = DateTime.now();
      final reloj = await RelojInterno.leer();

      // 3) Esperar la ubicación
      var resultado = await _esperarUbicacion(busqueda);
      while (resultado is! Position) {
        final e = resultado is UbicacionException
            ? resultado
            : UbicacionException(resultado.toString());
        final reintentar = await _mostrarErrorUbicacion(e, conReintento: true);
        if (!reintentar) return;
        busqueda = buscar();
        resultado = await _esperarUbicacion(busqueda);
      }
      final pos = resultado;
      if (!mounted) return;

      // 4) Confirmar
      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => PantallaConfirmar(
          fotoPath: foto.path,
          tipo: tipo,
          capturado: capturado,
          posicion: pos,
          sitio: ses.sitio,
        ),
      ));
      if (ok != true) return;

      // 5) Guardar en el teléfono y enviar
      final id = const Uuid().v4();
      final ruta = await Almacen.guardarFoto(foto.path, id);
      final dist = Ubicacion.distanciaAlSitio(pos, ses.sitio);
      final registro = Registro(
        id: id,
        tipo: tipo,
        capturadoEn: capturado.millisecondsSinceEpoch,
        lat: pos.latitude,
        lng: pos.longitude,
        precision: pos.accuracy,
        simulada: pos.isMocked,
        fotoPath: ruta,
        vida: vida,
        vidaDetalle: vidaDetalle,
        relojCaptura: reloj?.transcurrido,
        arranquesCaptura: reloj?.arranques,
        dentro: dist == null ? null : (dist <= ses.sitio.radio ? 'Sí' : 'No'),
        distancia: dist,
      );
      await Almacen.agregar(registro);
      await _cargar();
      await _sincronizar();

      final guardado = (await Almacen.registros())
          .firstWhere((r) => r.id == id, orElse: () => registro);
      final hora = DateFormat('HH:mm').format(capturado);
      _mensaje(guardado.estado == EstadoRegistro.enviado
          ? '${registro.etiqueta} registrada a las $hora ✓'
          : '${registro.etiqueta} de las $hora guardada en el teléfono. '
              'Se enviará en cuanto haya señal.');
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<Object> _esperarUbicacion(Future<Object> busqueda) async {
    if (!mounted) return busqueda;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            CircularProgressIndicator(),
            SizedBox(width: 18),
            Expanded(child: Text('Obteniendo ubicación…')),
          ]),
        ),
      ),
    );
    final r = await busqueda;
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    return r;
  }

  /// Devuelve true si el usuario quiere reintentar.
  Future<bool> _mostrarErrorUbicacion(UbicacionException e,
      {bool conReintento = false}) async {
    if (!mounted) return false;
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ubicación'),
        content: Text(e.mensaje),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancelar'),
              child: const Text('Cancelar')),
          if (e.abrirAjustesGps)
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'gps'),
                child: const Text('Activar GPS')),
          if (e.abrirAjustesApp)
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'app'),
                child: const Text('Abrir ajustes')),
          if (conReintento)
            FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () => Navigator.pop(ctx, 'reintentar'),
                child: const Text('Reintentar')),
        ],
      ),
    );
    if (r == 'gps') await Geolocator.openLocationSettings();
    if (r == 'app') await Geolocator.openAppSettings();
    return r == 'reintentar';
  }

  void _mensaje(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(texto),
        duration: const Duration(seconds: 5),
        backgroundColor: Marca.cafeOscuro,
      ));
  }

  Future<void> _otroRegistro() async {
    final tipo = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Marca.cremaClaro,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('¿QUÉ QUIERES REGISTRAR?',
                style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.5)),
          ),
          for (final e in tiposEtiqueta.entries)
            ListTile(
              leading: Icon(_icono(e.key), color: Marca.cafe),
              title: Text(e.value),
              onTap: () => Navigator.pop(ctx, e.key),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (tipo != null) _checar(tipo);
  }

  // ---------------------------------------------------------------- sesión

  Future<void> _cerrarSesion() async {
    final pendientes = await Almacen.pendientes();
    if (!mounted) return;
    if (pendientes > 0) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Registros sin enviar'),
          content: Text('Tienes $pendientes registro(s) guardado(s) en el teléfono. '
              'Conéctate a internet para enviarlos antes de cerrar sesión.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Entendido')),
          ],
        ),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar sesión'),
        content: const Text('¿Seguro que quieres salir?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, salir')),
        ],
      ),
    );
    if (ok == true) {
      await Almacen.borrarSesion();
      await Almacen.borrarRegistrosEnviados();
      await Avisos.cancelarTodo();
      _irALogin(null);
    }
  }

  void _irALogin(String? aviso) {
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const PantallaLogin()), (_) => false);
    if (aviso != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = Navigator.of(context, rootNavigator: true).context;
        if (ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(content: Text(aviso)));
        }
      });
    }
  }

  // ---------------------------------------------------------------- UI

  IconData _icono(String tipo) => switch (tipo) {
        'ENTRADA' => Icons.login,
        'SALIDA_COMIDA' => Icons.restaurant_outlined,
        'REGRESO_COMIDA' => Icons.restaurant_menu,
        _ => Icons.logout,
      };

  @override
  Widget build(BuildContext context) {
    final ses = _sesion;
    final ahora = DateTime.now();
    final sig = _siguientes();

    return Scaffold(
      appBar: AppBar(
        title: const Text('CHECADOR AMARÁS'),
        leading: Padding(
          padding: const EdgeInsets.all(8),
          child: Image.asset('assets/logo.png'),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'enviar') _sincronizar();
              if (v == 'salir') _cerrarSesion();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'enviar', child: Text('Enviar pendientes')),
              PopupMenuItem(value: 'salir', child: Text('Cerrar sesión')),
            ],
          ),
        ],
      ),
      body: ses == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              color: Marca.cafe,
              onRefresh: () async {
                await _sincronizar();
                await _refrescarDelServidor();
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  if (_configApp.desactualizada(Config.versionApp)) _bannerActualizar(),
                  // Saludo, fecha y hora
                  Text('Hola, ${ses.nombre.split(' ').first}',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Row(children: [
                    const Icon(Icons.place_outlined, size: 16, color: Marca.cafe),
                    const SizedBox(width: 4),
                    Text(ses.sitio.nombre, style: const TextStyle(color: Marca.cafe)),
                  ]),
                  if (ses.horario.definido)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(children: [
                        const Icon(Icons.schedule, size: 16, color: Marca.cafe),
                        const SizedBox(width: 4),
                        Text('Horario: ${ses.horario.descripcion}',
                            style: const TextStyle(color: Marca.cafe)),
                      ]),
                    ),
                  const SizedBox(height: 18),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Column(children: [
                        Text(DateFormat('HH:mm').format(ahora),
                            style: const TextStyle(
                                fontSize: 52, fontWeight: FontWeight.w300, height: 1)),
                        const SizedBox(height: 6),
                        Text(
                          DateFormat("EEEE d 'de' MMMM 'de' y").format(ahora).toUpperCase(),
                          style: const TextStyle(letterSpacing: 1.5, fontSize: 12),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_pendientes > 0) _bannerPendientes(),
                  const SizedBox(height: 10),

                  // Botones
                  if (_procesando)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    if (sig.principal != null)
                      FilledButton.icon(
                        onPressed: () => _checar(sig.principal!),
                        icon: Icon(_icono(sig.principal!)),
                        label: Text(tiposEtiqueta[sig.principal]!.toUpperCase()),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Marca.verde.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(children: [
                          Icon(Icons.check_circle_outline, color: Marca.verde),
                          SizedBox(width: 10),
                          Expanded(child: Text('Jornada terminada. ¡Buen descanso!')),
                        ]),
                      ),
                    if (sig.secundario != null) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => _checar(sig.secundario!),
                        icon: Icon(_icono(sig.secundario!)),
                        label: Text(tiposEtiqueta[sig.secundario]!.toUpperCase()),
                      ),
                    ],
                    TextButton(
                      onPressed: _otroRegistro,
                      child: const Text('Otro tipo de registro',
                          style: TextStyle(color: Marca.cafe)),
                    ),
                  ],
                  const SizedBox(height: 14),

                  // Registros de hoy
                  const Text('REGISTROS DE HOY',
                      style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2)),
                  const SizedBox(height: 8),
                  if (_hoy.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('Aún no tienes registros hoy.'),
                    )
                  else
                    Card(
                      child: Column(children: [
                        for (final r in _hoy.reversed) _filaRegistro(r),
                      ]),
                    ),
                ],
              ),
            ),
    );
  }

  /// Aviso de versión nueva (la versión mínima se define en la hoja Configuración).
  Widget _bannerActualizar() {
    final enlace = _configApp.enlace;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Marca.rojo.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Marca.rojo.withValues(alpha: 0.5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.system_update, color: Marca.rojo),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Hay una versión nueva del checador (${_configApp.versionMinima}). '
              'Tienes la ${Config.versionApp}. '
              '${enlace.isEmpty ? 'Pide el archivo de instalación a TI.' : 'Descárgala e instálala encima de esta; no pierdes tus registros.'}',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ]),
        if (enlace.isNotEmpty) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: Marca.rojo, minimumSize: const Size(0, 44)),
            onPressed: () => _abrirEnlace(enlace),
            icon: const Icon(Icons.download),
            label: const Text('DESCARGAR ACTUALIZACIÓN'),
          ),
        ],
      ]),
    );
  }

  Future<void> _abrirEnlace(String enlace) async {
    final uri = Uri.tryParse(enlace);
    var ok = false;
    if (uri != null) {
      try {
        ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        ok = false;
      }
    }
    if (!ok) _mensaje('No se pudo abrir el enlace. Pide el archivo de instalación a TI.');
  }

  Widget _bannerPendientes() {
    final error = _sync.ultimoError;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Marca.ambar.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Marca.ambar.withValues(alpha: 0.5)),
      ),
      child: Row(children: [
        _sync.enviando
            ? const SizedBox(
                width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.cloud_upload_outlined, color: Marca.ambar),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _sync.enviando
                ? 'Enviando $_pendientes registro(s)…'
                : '$_pendientes registro(s) guardado(s) en el teléfono. '
                    'Se enviarán en cuanto haya señal.'
                    '${error != null ? '\n($error)' : ''}',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ]),
    );
  }

  Widget _filaRegistro(Registro r) {
    late final Widget icono;
    late final String estado;
    switch (r.estado) {
      case EstadoRegistro.enviado:
        icono = const Icon(Icons.cloud_done_outlined, color: Marca.verde);
        estado = 'Enviado';
      case EstadoRegistro.rechazado:
        icono = const Icon(Icons.error_outline, color: Marca.rojo);
        estado = 'No se pudo enviar: ${r.error ?? ''}';
      default:
        icono = const Icon(Icons.schedule, color: Marca.ambar);
        estado = 'Pendiente de enviar';
    }
    final ubic = switch (r.dentro) {
      'Sí' => ' · En el sitio',
      'No' => ' · Fuera del sitio'
          '${r.distancia != null ? ' (${formatoDistancia(r.distancia!)})' : ''}',
      _ => '',
    };
    return ListTile(
      leading: Icon(_icono(r.tipo), color: Marca.cafe),
      title: Text(r.etiqueta, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('$estado$ubic', style: const TextStyle(fontSize: 12)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(DateFormat('HH:mm').format(r.fecha),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(width: 8),
        icono,
      ]),
    );
  }
}

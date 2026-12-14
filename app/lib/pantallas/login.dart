import 'package:material_ui/material_ui.dart';

import '../almacen.dart';
import '../api.dart';
import '../modelos.dart';
import '../tema.dart';
import 'inicio.dart';

class PantallaLogin extends StatefulWidget {
  const PantallaLogin({super.key});

  @override
  State<PantallaLogin> createState() => _PantallaLoginState();
}

class _PantallaLoginState extends State<PantallaLogin> {
  final _usuario = TextEditingController();
  final _password = TextEditingController();
  bool _cargando = false;
  bool _verPassword = false;
  String? _error;

  @override
  void dispose() {
    _usuario.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    FocusScope.of(context).unfocus();
    final usuario = _usuario.text.trim().toLowerCase();
    final password = _password.text;
    if (usuario.isEmpty || password.isEmpty) {
      setState(() => _error = 'Escribe tu usuario y contraseña');
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final r = await Api.post(
        {'accion': 'login', 'usuario': usuario, 'password': password},
        timeout: const Duration(seconds: 30),
      );
      await Almacen.guardarSesion(Sesion.fromJson(r));
      await Almacen.guardarConfigApp(r['app']);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const PantallaInicio()));
    } on ApiException catch (e) {
      setState(() => _error = e.sinConexion
          ? 'Sin conexión. Para iniciar sesión la primera vez necesitas internet.'
          : e.mensaje);
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Image.asset('assets/logo.png', height: 150),
                const SizedBox(height: 12),
                const Text(
                  'SIEMPRE AMARÁS',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Marca.tinta,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    letterSpacing: 4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'CHECADOR DE ASISTENCIA',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Marca.cafe.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                    letterSpacing: 3,
                  ),
                ),
                const SizedBox(height: 36),
                TextField(
                  controller: _usuario,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Usuario',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _password,
                  obscureText: !_verPassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _entrar(),
                  decoration: InputDecoration(
                    labelText: 'Contraseña',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(_verPassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined),
                      onPressed: () =>
                          setState(() => _verPassword = !_verPassword),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Marca.rojo, fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _cargando ? null : _entrar,
                  child: _cargando
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5, color: Marca.crema))
                      : const Text('ENTRAR'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

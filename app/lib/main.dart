import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'almacen.dart';
import 'pantallas/inicio.dart';
import 'pantallas/login.dart';
import 'tema.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await initializeDateFormatting('es_MX');
  Intl.defaultLocale = 'es_MX';
  final sesion = await Almacen.sesion();
  runApp(CheckadorApp(conSesion: sesion != null));
}

class CheckadorApp extends StatelessWidget {
  final bool conSesion;
  const CheckadorApp({super.key, required this.conSesion});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Checador Amarás',
      debugShowCheckedModeBanner: false,
      theme: temaAmaras(),
      home: conSesion ? const PantallaInicio() : const PantallaLogin(),
    );
  }
}

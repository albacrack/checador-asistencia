import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import '../modelos.dart';
import '../tema.dart';
import '../ubicacion.dart';

String formatoDistancia(double m) =>
    m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(1)} km';

/// Muestra la foto, la hora y la ubicación antes de guardar la checada.
class PantallaConfirmar extends StatelessWidget {
  final String fotoPath;
  final String tipo;
  final DateTime capturado;
  final Position posicion;
  final Sitio sitio;

  const PantallaConfirmar({
    super.key,
    required this.fotoPath,
    required this.tipo,
    required this.capturado,
    required this.posicion,
    required this.sitio,
  });

  @override
  Widget build(BuildContext context) {
    final distancia = Ubicacion.distanciaAlSitio(posicion, sitio);
    final etiqueta = tiposEtiqueta[tipo] ?? tipo;

    Widget aviso;
    if (posicion.isMocked) {
      aviso = _Aviso(
        color: Marca.rojo,
        icono: Icons.gpp_maybe_outlined,
        texto: 'El teléfono reporta una ubicación simulada. El registro quedará marcado para revisión.',
      );
    } else if (distancia == null) {
      aviso = _Aviso(
        color: Marca.cafe,
        icono: Icons.location_on_outlined,
        texto: 'Ubicación capturada (±${posicion.accuracy.round()} m). '
            'Tu sitio (${sitio.nombre}) aún no tiene coordenadas registradas.',
      );
    } else if (distancia <= sitio.radio) {
      aviso = _Aviso(
        color: Marca.verde,
        icono: Icons.where_to_vote_outlined,
        texto: 'Estás en ${sitio.nombre} (a ${formatoDistancia(distancia)}).',
      );
    } else {
      aviso = _Aviso(
        color: Marca.ambar,
        icono: Icons.wrong_location_outlined,
        texto: 'Estás fuera de ${sitio.nombre} (a ${formatoDistancia(distancia)}). '
            'El registro se guarda de todos modos y queda marcado como "fuera del sitio".',
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('CONFIRMAR REGISTRO')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: Image.file(File(fotoPath), fit: BoxFit.cover),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              etiqueta.toUpperCase(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2),
            ),
            const SizedBox(height: 4),
            Text(
              DateFormat("EEEE d 'de' MMMM, HH:mm").format(capturado),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15),
            ),
            const SizedBox(height: 16),
            aviso,
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.check),
              label: Text('CONFIRMAR ${etiqueta.toUpperCase()}'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('CANCELAR'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Aviso extends StatelessWidget {
  final Color color;
  final IconData icono;
  final String texto;
  const _Aviso({required this.color, required this.icono, required this.texto});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(texto, style: const TextStyle(fontSize: 14))),
        ],
      ),
    );
  }
}

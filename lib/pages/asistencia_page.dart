import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_colors.dart';
import '../repositories/asistencia_repository.dart';

class AsistenciaPage extends StatefulWidget {
  const AsistenciaPage({super.key});

  @override
  State<AsistenciaPage> createState() => _AsistenciaPageState();
}

class _AsistenciaPageState extends State<AsistenciaPage> {
  final AsistenciaRepository _repo = AsistenciaRepository.instance;

  AsistenciaDia _hoy = const AsistenciaDia();
  List<JornadaDia> _jornadas = [];
  bool _isLoading = true;
  bool _isMarcando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _isLoading = true);
    // 1. Pintar de inmediato lo que ya hay local.
    final hoy = await _repo.getHoy();
    final jornadas = await _repo.getHistorialAgrupado();
    if (mounted) {
      setState(() {
        _hoy = hoy;
        _jornadas = jornadas;
        _isLoading = false;
      });
    }

    // 2. Traer del servidor lo que falte localmente (ej. tras reinstalar o
    // cambiar de dispositivo) y refrescar si llegó algo nuevo.
    try {
      final nuevos = await _repo.descargarHistorialDesdeServidor();
      if (nuevos > 0 && mounted) {
        final hoyActualizado = await _repo.getHoy();
        final jornadasActualizadas = await _repo.getHistorialAgrupado();
        setState(() {
          _hoy = hoyActualizado;
          _jornadas = jornadasActualizadas;
        });
      }
    } catch (e) {
      print('⚠️ [AsistenciaPage] error sincronizando historial: $e');
    }
  }

  Future<void> _abrirEnMaps(double lat, double lng) async {
    final uri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir el mapa: $e')),
        );
      }
    }
  }

  Future<void> _marcar(TipoAsistencia tipo) async {
    setState(() => _isMarcando = true);
    final error = await _repo.marcar(tipo);
    if (!mounted) return;
    setState(() => _isMarcando = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ?? '✅ ${tipo.label} registrada'),
        backgroundColor: error != null ? AppColors.errorColor : Colors.green,
        behavior: SnackBarBehavior.floating,
      ),
    );

    if (error == null) await _cargar();
  }

  String _hora(dynamic isoString) {
    if (isoString == null) return '--:--';
    final parsed = DateTime.tryParse(isoString.toString());
    if (parsed == null) return '--:--';
    return DateFormat('hh:mm a').format(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundColor,
      appBar: AppBar(
        title: const Text('Mi Jornada'),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.primaryColor))
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildEstadoHoy(),
                  const SizedBox(height: 24),
                  _buildBotonMarcar(),
                  const SizedBox(height: 28),
                  Text(
                    'Historial de jornadas',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey[700],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_jornadas.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Text(
                          'Sin marcas registradas todavía',
                          style: TextStyle(color: Colors.grey[500]),
                        ),
                      ),
                    )
                  else
                    ..._jornadas.map(_buildJornadaCard),
                ],
              ),
            ),
    );
  }

  Widget _buildEstadoHoy() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primaryColor, AppColors.secondaryColor],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            DateFormat("EEEE d 'de' MMMM", 'es').format(DateTime.now()),
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _marcaTile(
                  'Entrada',
                  _hora(_hoy.entrada?['recorded_at']),
                  Icons.login,
                  _hoy.tieneEntrada,
                ),
              ),
              Container(width: 1, height: 42, color: Colors.white24),
              Expanded(
                child: _marcaTile(
                  'Salida',
                  _hora(_hoy.salida?['recorded_at']),
                  Icons.logout,
                  _hoy.tieneSalida,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _marcaTile(String label, String hora, IconData icon, bool marcado) {
    return Column(
      children: [
        Icon(icon, color: marcado ? Colors.white : Colors.white38, size: 20),
        const SizedBox(height: 6),
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 11)),
        Text(
          hora,
          style: TextStyle(
            color: marcado ? Colors.white : Colors.white38,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildBotonMarcar() {
    final siguiente = _hoy.siguiente;

    if (siguiente == null) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.green[50],
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.green[300]!),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green[700]),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Jornada completa. Buen trabajo.',
                style: TextStyle(
                  color: Colors.green[800],
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final esEntrada = siguiente == TipoAsistencia.entrada;

    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton.icon(
        onPressed: _isMarcando ? null : () => _marcar(siguiente),
        icon: _isMarcando
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              )
            : Icon(esEntrada ? Icons.login : Icons.logout),
        label: Text(
          _isMarcando
              ? 'Registrando...'
              : esEntrada
                  ? 'Marcar entrada'
                  : 'Marcar salida',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor:
              esEntrada ? AppColors.primaryColor : AppColors.secondaryColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  Widget _buildJornadaCard(JornadaDia jornada) {
    final fecha = DateTime.tryParse(jornada.localDay);
    final completa = jornada.tieneEntrada && jornada.tieneSalida;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.grey[200]!),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    fecha != null
                        ? DateFormat("EEEE d 'de' MMM", 'es').format(fecha)
                        : jornada.localDay,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (completa ? Colors.green : Colors.orange).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    jornada.duracionTexto,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: completa ? Colors.green[700] : Colors.orange[800],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _marcaHistorialTile(jornada.entrada, 'Entrada', Icons.login, AppColors.primaryColor)),
                Container(width: 1, height: 44, color: Colors.grey[200]),
                Expanded(child: _marcaHistorialTile(jornada.salida, 'Salida', Icons.logout, AppColors.secondaryColor)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _marcaHistorialTile(Map<String, dynamic>? marca, String label, IconData icon, Color color) {
    if (marca == null) {
      return Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: Colors.grey[350]),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[400])),
            Text('--:--', style: TextStyle(fontSize: 13, color: Colors.grey[400])),
          ],
        ),
      );
    }

    final fecha = DateTime.tryParse(marca['recorded_at']?.toString() ?? '');
    final pendiente = marca['sincronizado'] == 0;
    final lat = (marca['lat'] as num?)?.toDouble();
    final lng = (marca['lng'] as num?)?.toDouble();

    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[600])),
              const Spacer(),
              Icon(
                pendiente ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                size: 14,
                color: pendiente ? Colors.orange[600] : Colors.green[600],
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            fecha != null ? DateFormat('hh:mm a').format(fecha.toLocal()) : '--:--',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          if (lat != null && lng != null && (lat != 0 || lng != 0))
            GestureDetector(
              onTap: () => _abrirEnMaps(lat, lng),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.map_outlined, size: 11, color: Colors.grey[500]),
                  const SizedBox(width: 2),
                  Text(
                    '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}',
                    style: TextStyle(fontSize: 9.5, color: Colors.grey[500]),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../models/visita_model.dart';
import '../repositories/visita_repository.dart';

/// Reporte local de motivos de cancelación de visitas, ordenado de mayor a
/// menor frecuencia. Ayuda al vendedor (y a quien revise su dispositivo) a
/// ver patrones — ej. si "Cliente ausente" domina en cierta zona, conviene
/// replanificar horarios de visita en vez de seguir insistiendo igual.
class ReporteCancelacionesPage extends StatefulWidget {
  const ReporteCancelacionesPage({super.key});

  @override
  State<ReporteCancelacionesPage> createState() => _ReporteCancelacionesPageState();
}

class _ReporteCancelacionesPageState extends State<ReporteCancelacionesPage> {
  final VisitaRepository _visitaRepo = VisitaRepository();
  bool _isLoading = true;
  List<MapEntry<String, int>> _conteos = [];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _isLoading = true);
    final conteos = await _visitaRepo.contarMotivosCancelacion();
    if (mounted) {
      setState(() {
        _conteos = conteos;
        _isLoading = false;
      });
    }
  }

  String _label(String codigo) =>
      VisitaModel.motivosCancelacion[codigo] ?? 'Sin categoría';

  @override
  Widget build(BuildContext context) {
    final total = _conteos.fold<int>(0, (sum, e) => sum + e.value);
    final maxValor = _conteos.isEmpty ? 1 : _conteos.first.value;

    return Scaffold(
      backgroundColor: AppColors.backgroundColor,
      appBar: AppBar(
        title: const Text('Motivos de Cancelación'),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: RefreshIndicator(
        onRefresh: _cargar,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primaryColor))
            : _conteos.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      SizedBox(height: MediaQuery.of(context).size.height * 0.25),
                      Icon(Icons.event_available_rounded, size: 64, color: Colors.grey[300]),
                      const SizedBox(height: 12),
                      Center(
                        child: Text(
                          'Sin visitas canceladas todavía',
                          style: TextStyle(color: Colors.grey[500], fontSize: 14),
                        ),
                      ),
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.primaryColor.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.event_busy_rounded, color: AppColors.primaryColor, size: 28),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$total visita${total != 1 ? 's' : ''} cancelada${total != 1 ? 's' : ''}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.textPrimary),
                                  ),
                                  const Text(
                                    'Agrupadas por motivo, de mayor a menor frecuencia',
                                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      ..._conteos.map((e) {
                        final porcentaje = total == 0 ? 0.0 : e.value / total;
                        final anchoBarra = e.value / maxValor;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _label(e.key),
                                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                    ),
                                  ),
                                  Text(
                                    '${e.value} (${(porcentaje * 100).toStringAsFixed(0)}%)',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  return Stack(
                                    children: [
                                      Container(
                                        height: 10,
                                        width: constraints.maxWidth,
                                        decoration: BoxDecoration(
                                          color: Colors.grey[200],
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                      ),
                                      Container(
                                        height: 10,
                                        width: constraints.maxWidth * anchoBarra,
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryColor,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
      ),
    );
  }
}

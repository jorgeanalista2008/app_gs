import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../models/visita_model.dart';
import '../models/customer_360_model.dart';
import '../models/encuesta_model.dart';
import '../repositories/encuesta_repository.dart';
import '../repositories/survey_repository.dart';
import '../services/database_helper.dart';
import '../models/pregunta_model.dart';
import '../molecules/customer_360_card.dart';
import '../services/sync_service.dart';
import '../services/auth_service.dart';
import '../core/env.dart';
import '../organisms/customer_appointment_contact_sheet.dart';
import '../organisms/cancelar_visita_dialog.dart';

bool _looksLikeFilePath(String raw) =>
    (raw.startsWith('/') && !raw.startsWith('/images/')) ||
    raw.startsWith('file:') ||
    (raw.length > 2 && raw[1] == ':');

Widget _imageFromRaw(String raw, {required BoxFit fit}) {
  if (_looksLikeFilePath(raw)) {
    final path = raw.startsWith('file:') ? Uri.parse(raw).toFilePath() : raw;
    final file = File(path);
    if (file.existsSync()) {
      return Image.file(file, fit: fit);
    }
  }
  if (raw.startsWith('http://') || raw.startsWith('https://')) {
    return Image.network(
      raw,
      fit: fit,
      errorBuilder: (context, error, stackTrace) => const Center(
        child: Icon(Icons.broken_image, color: Colors.grey, size: 32),
      ),
    );
  }
  if (raw.startsWith('/')) {
    final fullUrl = '${Env.apiBaseUrl}$raw';
    return Image.network(
      fullUrl,
      fit: fit,
      errorBuilder: (context, error, stackTrace) => const Center(
        child: Icon(Icons.broken_image, color: Colors.grey, size: 32),
      ),
    );
  }
  try {
    final normalized = raw.startsWith('data:')
        ? raw.split(',').last
        : raw.replaceAll(RegExp(r'\s'), '');
    return Image.memory(
      base64Decode(normalized),
      fit: fit,
      errorBuilder: (context, error, stackTrace) => const Center(
        child: Icon(Icons.broken_image, color: Colors.grey, size: 32),
      ),
    );
  } catch (_) {
    return const Center(
      child: Icon(Icons.broken_image, color: Colors.grey, size: 32),
    );
  }
}

class DetalleVisitaPage extends StatefulWidget {
  final VisitaModel visita;

  const DetalleVisitaPage({super.key, required this.visita});

  @override
  State<DetalleVisitaPage> createState() => _DetalleVisitaPageState();
}

class _DetalleVisitaPageState extends State<DetalleVisitaPage> {
  final EncuestaRepository _encuestaRepo = EncuestaRepository();
  final SurveyRepository _surveyRepo = SurveyRepository.instance;
  late VisitaModel _visita;
  StreamSubscription<bool>? _syncSub;

  bool _isLoading = true;
  List<dynamic> _respuestas = [];
  double? _lat;
  double? _lng;
  String? _foto1Raw;
  String? _foto2Raw;
  final Map<String, List<PreguntaOption>> _preguntasOpciones = {};

  // Survey Packs
  Customer360? _customer360;
  bool _loadingCustomer360 = false;

  // Encuesta por Visita
  EncuestaModel? _encuestaVisita;
  bool _loadingEncuestaVisita = false;

  @override
  void initState() {
    super.initState();
    _visita = widget.visita;
    _loadDetalle();

    _syncSub = SyncService.instance.syncingStream.listen((syncing) {
      if (!syncing && mounted) {
        _loadDetalle();
      }
    });
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    super.dispose();
  }

  Future<void> _loadDetalle() async {
    setState(() => _isLoading = true);
    try {
      final db = await DatabaseHelper.instance.database;

      // 1. Recargar modelo actualizado desde SQLite
      final vRows = await db.query(
        'visitas',
        where: 'id = ?',
        whereArgs: [widget.visita.id],
        limit: 1,
      );
      if (vRows.isNotEmpty) {
        _visita = VisitaModel.fromJson(vRows.first);
      }

      // 2. Cargar catálogo local de opciones de preguntas
      final preguntasData = await db.query('preguntas');
      for (var p in preguntasData) {
        final qId = p['id']?.toString() ?? '';
        final opcionesStr = p['opciones']?.toString() ?? '';
        _preguntasOpciones[qId] = PreguntaOption.parseOptions(opcionesStr);
      }

      bool loadedFromBackend = false;

      // 3. Si la visita está sincronizada (o tiene ID numérico del backend), traer de la API
      if (_visita.sincronizado || !widget.visita.id.startsWith('visita_')) {
        final userId = AuthService.instance.userId;
        String? username;
        String? pass;
        if (userId != null) {
          final userLocal = await DatabaseHelper.instance.getUsuario(userId);
          if (userLocal != null) {
            username = userLocal['username'];
            pass = userLocal['password'];
          }
        }

        if (username != null && pass != null) {
          final apiResult = await _encuestaRepo.fetchVisitaConRespuestasFromApi(
            visitId: _visita.id,
            email: username,
            password: pass,
          );

          if (apiResult != null && apiResult['answers'] is List) {
            _respuestas = apiResult['answers'] as List;
            _lat = (apiResult['latitude'] is num) ? (apiResult['latitude'] as num).toDouble() : _lat;
            _lng = (apiResult['longitude'] is num) ? (apiResult['longitude'] as num).toDouble() : _lng;
            _foto1Raw = apiResult['photo_1_url']?.toString() ??
                        apiResult['photo_1']?.toString() ??
                        (apiResult['photo_1_id'] != null ? '/images/${apiResult['photo_1_id']}/file' : null);
            _foto2Raw = apiResult['photo_2_url']?.toString() ??
                        apiResult['photo_2']?.toString() ??
                        (apiResult['photo_2_id'] != null ? '/images/${apiResult['photo_2_id']}/file' : null);
            loadedFromBackend = true;
          }
        }
      }

      // 4. Si faltan fotos o la visita es local offline / sin sincronizar, consultar SQLite local
      if (!loadedFromBackend || (_foto1Raw == null && _foto2Raw == null)) {
        final rows = await _encuestaRepo.getRespuestas(widget.visita.id);
        if (rows.isNotEmpty) {
          final row = rows.first;
          final rawJson = row['respuestas_json'] as String?;
          if (!loadedFromBackend && rawJson != null && rawJson.isNotEmpty) {
            _respuestas = jsonDecode(rawJson) as List;
          }
          if (!loadedFromBackend) {
            _lat = row['lat'] as double?;
            _lng = row['lng'] as double?;
          }
          _foto1Raw ??= row['foto1_path'] as String?;
          _foto2Raw ??= row['foto2_path'] as String?;
        }
      }

      // Cargar encuesta específica de la visita
      _loadEncuestaVisita();

      // Cargar ficha 360 del cliente (Survey Packs)
      _loadCustomer360();
    } catch (e) {
      debugPrint('Error cargando detalle de visita: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadEncuestaVisita() async {
    setState(() => _loadingEncuestaVisita = true);
    try {
      final encuesta = await _encuestaRepo.getEncuestaVisita(widget.visita.id);
      if (mounted) {
        setState(() => _encuestaVisita = encuesta);
      }
    } catch (e) {
      debugPrint('Error cargando encuesta de visita: $e');
    } finally {
      if (mounted) setState(() => _loadingEncuestaVisita = false);
    }
  }

  Future<void> _loadCustomer360() async {
    setState(() => _loadingCustomer360 = true);
    try {
      final customer360 = await _surveyRepo.getCustomer360(
        customerId: widget.visita.customerId,
      );
      if (mounted) {
        setState(() => _customer360 = customer360);
      }
    } catch (e) {
      debugPrint('Error cargando ficha 360: $e');
    } finally {
      if (mounted) setState(() => _loadingCustomer360 = false);
    }
  }

  Color _getPrioridadColor(int priority) {
    switch (priority) {
      case 1:
        return Colors.red[700]!;
      case 2:
        return Colors.orange[700]!;
      case 3:
        return Colors.blue[700]!;
      default:
        return Colors.green[700]!;
    }
  }

  void _verImagenCompleta(String rawImage, String titulo) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              title: Text(titulo, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              backgroundColor: Colors.transparent,
              elevation: 0,
              foregroundColor: Colors.black,
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            ClipRRect(
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(16),
              ),
              child: _imageFromRaw(rawImage, fit: BoxFit.contain),
            ),
          ],
        ),
      ),
    );
  }

  /// Igual que [_buildPhotoThumbnail] pero con un badge "Pendiente de subir"
  /// cuando la foto aún no tiene `cancel_photo_X_id` (se subió localmente
  /// pero el POST al servidor de imágenes no se confirmó todavía).
  Widget _buildEvidenciaThumb(String rawImage, String label, {required bool subida}) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _buildPhotoThumbnail(rawImage, label),
        if (!subida)
          Positioned(
            top: -4,
            right: -4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.orange[700],
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 3),
                ],
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud_off, color: Colors.white, size: 10),
                  SizedBox(width: 3),
                  Text(
                    'Pendiente',
                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPhotoThumbnail(String rawImage, String label) {
    return GestureDetector(
      onTap: () => _verImagenCompleta(rawImage, label),
      child: Column(
        children: [
          Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey[300]!),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: _imageFromRaw(rawImage, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isCancelada = _visita.isCancelada;
    final bool isPendiente = _visita.isPendiente;
    final Color statusColor;
    final String statusText;
    final IconData statusIcon;

    if (isCancelada) {
      statusColor = Colors.red;
      statusText = _visita.sincronizado ? 'Cancelada' : 'Cancelada (por subir)';
      statusIcon = Icons.cancel;
    } else if (isPendiente) {
      statusColor = Colors.orange;
      statusText = 'Pendiente';
      statusIcon = Icons.pending_actions;
    } else {
      statusColor = _visita.sincronizado ? Colors.green : Colors.blue;
      statusText = _visita.sincronizado ? 'Sincronizada' : 'Completada (Sin subir)';
      statusIcon = _visita.sincronizado ? Icons.cloud_done : Icons.cloud_upload;
    }

    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: const Text('Detalle de Visita'),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (_visita.isPendiente)
            IconButton(
              icon: const Icon(Icons.cancel_outlined),
              tooltip: 'Cancelar visita',
              onPressed: () async {
                final result = await CancelarVisitaDialog.show(context, _visita);
                if (result == true) {
                  _loadDetalle();
                }
              },
            ),
          IconButton(
            icon: const Icon(Icons.contact_phone_outlined),
            tooltip: 'Contacto y WhatsApp',
            onPressed: () => CustomerAppointmentContactSheet.show(context, _visita),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.primaryColor))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // BANNER CANCELACIÓN (si aplica)
                  if (_visita.isCancelada) ...[
                    Card(
                      color: Colors.red[50],
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: Colors.red[200]!),
                      ),
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.cancel, color: Colors.red, size: 22),
                                const SizedBox(width: 8),
                                const Text(
                                  'Visita Cancelada',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.red,
                                  ),
                                ),
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.red.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    _visita.sincronizado ? 'Sincronizada' : 'Por subir',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.red,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (_visita.cancelReasonCode != null) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.red.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  _visita.cancelReasonLabel,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.red,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            const Text(
                              'Motivo informado por el vendedor:',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              (_visita.cancelReasonNote?.isNotEmpty ?? false)
                                  ? _visita.cancelReasonNote!
                                  : (_visita.notes.isNotEmpty
                                      ? _visita.notes
                                      : 'Sin motivo especificado.'),
                              style: TextStyle(fontSize: 13, color: Colors.red[900]),
                            ),
                            if (_visita.tieneEvidenciaCancelacion) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Evidencia fotográfica:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  if (_visita.cancelPhoto1Path != null)
                                    _buildEvidenciaThumb(
                                      _visita.cancelPhoto1Path!,
                                      'Evidencia 1',
                                      subida: _visita.cancelPhoto1Id != null,
                                    ),
                                  if (_visita.cancelPhoto1Path != null && _visita.cancelPhoto2Path != null)
                                    const SizedBox(width: 12),
                                  if (_visita.cancelPhoto2Path != null)
                                    _buildEvidenciaThumb(
                                      _visita.cancelPhoto2Path!,
                                      'Evidencia 2',
                                      subida: _visita.cancelPhoto2Id != null,
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // CARD GENERAL INFO
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor: AppColors.primaryColor.withValues(alpha: 0.1),
                                child: Text(
                                  _visita.customerName.isNotEmpty
                                      ? _visita.customerName[0].toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.primaryColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _visita.customerName,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'RIF: ${_visita.taxId} | Cód: ${_visita.codeClientProfit}',
                                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          if (_visita.city.isNotEmpty) ...[
                            Row(
                              children: [
                                const Icon(Icons.location_on, size: 16, color: Colors.grey),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _visita.address.isNotEmpty
                                        ? '${_visita.address}, ${_visita.city}'
                                        : _visita.city,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                          ],
                          Row(
                            children: [
                              const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
                              const SizedBox(width: 8),
                              Text(
                                _visita.fechaRango,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _getPrioridadColor(_visita.priority).withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _getPrioridadColor(_visita.priority).withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Text(
                                  _visita.prioridadTexto,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _getPrioridadColor(_visita.priority),
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      statusIcon,
                                      size: 14,
                                      color: statusColor,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      statusText,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: statusColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_visita.duracionTexto != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.blue.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.timer_outlined, size: 14, color: Colors.blue[700]),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Duración: ${_visita.duracionTexto}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.blue[700],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          if (_visita.notes.isNotEmpty && !_visita.isCancelada) ...[
                            const Divider(height: 24),
                            const Text(
                              'Notas de Planificación:',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _visita.notes,
                              style: TextStyle(fontSize: 13, color: Colors.grey[800]),
                            ),
                          ],
                          const SizedBox(height: 14),
                          InkWell(
                            onTap: () => CustomerAppointmentContactSheet.show(context, _visita),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF25D366).withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFF25D366).withValues(alpha: 0.3)),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.contact_phone_outlined, size: 16, color: Color(0xFF075E54)),
                                  const SizedBox(width: 8),
                                  const Text(
                                    'Ver Contacto • Ubicación • WhatsApp',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF075E54),
                                    ),
                                  ),
                                  const Spacer(),
                                  const Icon(Icons.chevron_right, size: 16, color: Color(0xFF075E54)),
                                ],
                              ),
                            ),
                          ),
                          if (_visita.isPendiente) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  final result = await CancelarVisitaDialog.show(context, _visita);
                                  if (result == true) {
                                    _loadDetalle();
                                  }
                                },
                                icon: const Icon(Icons.cancel_outlined, size: 16, color: Colors.red),
                                label: const Text(
                                  'Cancelar Visita Programada',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.red),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: Colors.red.withValues(alpha: 0.5)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // FICHA 360 + ENCUESTA SURVEY PACKS
                  if (_customer360 != null) ...[
                    // Ficha 360 del cliente
                    Card(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      elevation: 2,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Customer360Card(customer360: _customer360!),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Formulario de encuesta asignada a esta visita
                    if (_loadingEncuestaVisita)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: AppColors.primaryColor,
                          ),
                        ),
                      )
                    else if (_encuestaVisita != null && _encuestaVisita!.questions.isNotEmpty)
                      Card(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        elevation: 2,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.assignment, color: AppColors.primaryColor, size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _encuestaVisita!.packName ?? 'Encuesta personalizada',
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 24),
                              ..._encuestaVisita!.questions.map((pregunta) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        pregunta.description,
                                        style: const TextStyle(fontWeight: FontWeight.w500),
                                      ),
                                      const SizedBox(height: 8),
                                      // Aquí va el widget de respuesta según el tipo
                                      Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          border: Border.all(color: Colors.grey[300]!),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'Tipo: ${pregunta.questionType}',
                                          style: TextStyle(color: Colors.grey[600]),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      )
                    else if (_encuestaVisita != null)
                      Card(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        elevation: 2,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Center(
                            child: Column(
                              children: [
                                Icon(Icons.assignment_outlined, size: 40, color: Colors.grey[400]),
                                const SizedBox(height: 12),
                                Text(
                                  'Esta visita no tiene pack asignado',
                                  style: TextStyle(
                                    color: Colors.grey[600],
                                    fontStyle: FontStyle.italic,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Seleccione un pack al crear la visita',
                                  style: TextStyle(
                                    color: Colors.grey[500],
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                  ] else if (_loadingCustomer360)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppColors.primaryColor,
                        ),
                      ),
                    ),

                  // CARD RESPUESTAS DE ENCUESTA
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.assignment, color: AppColors.primaryColor, size: 20),
                              SizedBox(width: 8),
                              Text(
                                'Resultados de la Encuesta',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          if (_respuestas.isEmpty)
                            const Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 20),
                                child: Text(
                                  'No hay respuestas registradas para esta visita.',
                                  style: TextStyle(color: Colors.grey, fontStyle: FontStyle.italic),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          else
                            ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: _respuestas.length,
                              separatorBuilder: (context, index) => const Divider(height: 20),
                              itemBuilder: (context, index) {
                                final res = _respuestas[index] as Map<String, dynamic>;
                                final questionText = res['question_text'] ??
                                    res['description'] ??
                                    res['question_description'] ??
                                    'Pregunta ${res['question_id']}';
                                final optionId = res['answer_option']?.toString();
                                final text = res['answer_text']?.toString();

                                String displayText = 'Sin responder';
                                if (optionId != null && optionId.isNotEmpty) {
                                  List<PreguntaOption> opts = _preguntasOpciones[res['question_id']?.toString() ?? ''] ?? [];
                                  if (opts.isEmpty && res['response_options'] != null) {
                                    opts = PreguntaOption.parseOptions(res['response_options'].toString());
                                  }
                                  final match = opts.firstWhere(
                                    (o) => o.id == optionId || o.id == int.tryParse(optionId)?.toString(),
                                    orElse: () => PreguntaOption(id: optionId, label: optionId),
                                  );
                                  displayText = match.label;
                                } else if (text != null && text.isNotEmpty) {
                                  displayText = text;
                                }

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      questionText,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: Colors.grey[50],
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: Colors.grey[200]!),
                                      ),
                                      child: Text(
                                        displayText,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: (displayText == 'Sin responder')
                                              ? Colors.grey
                                              : AppColors.textPrimary,
                                          fontWeight: (optionId != null)
                                              ? FontWeight.w600
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // UBICACIÓN Y FOTOS
                  if ((_lat != null && _lng != null) || (_foto1Raw != null || _foto2Raw != null))
                    Card(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      elevation: 2,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.photo_library, color: AppColors.primaryColor, size: 20),
                                SizedBox(width: 8),
                                Text(
                                  'Evidencia en Campo',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                            const Divider(height: 24),
                            if (_lat != null && _lng != null) ...[
                              Row(
                                children: [
                                  const Icon(Icons.my_location, size: 16, color: Colors.blue),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Coordenadas: $_lat, $_lng',
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                            ],
                            if (_foto1Raw != null || _foto2Raw != null)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  if (_foto1Raw != null)
                                    _buildPhotoThumbnail(_foto1Raw!, 'Foto del Local'),
                                  if (_foto2Raw != null)
                                    _buildPhotoThumbnail(_foto2Raw!, 'Foto Adicional'),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

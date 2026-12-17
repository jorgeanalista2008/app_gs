import 'dart:convert';
import '../models/visita_model.dart';
import '../services/database_helper.dart';
import '../services/sync_queue_service.dart';
import '../services/connectivity_service.dart';
import '../services/image_upload_service.dart';
import 'generic_repository.dart';

class VisitaRepository {
  final GenericRepository _repo = GenericRepository.instance;
  static const String scheduleEntityType = 'visit_schedule';
  static const String scheduleStatusEntityType = 'visit_schedule_status';

  /// Registra handler en cola para mapear el server_id de una agenda
  /// ad-hoc ("Nueva Visita") tras subirse. Llamar UNA VEZ en main.dart.
  static void registerSyncHandlers() {
    SyncQueueService.instance.registerSuccessHandler(
      scheduleEntityType,
      _onScheduleCreated,
    );
    SyncQueueService.instance.registerSuccessHandler(
      scheduleStatusEntityType,
      _onScheduleStatusUpdated,
    );
  }

  static Future<void> _onScheduleStatusUpdated(
    Map<String, dynamic> operation,
    String responseBody,
  ) async {
    final localId = operation['entity_local_id']?.toString();
    if (localId == null) return;
    try {
      final db = await DatabaseHelper.instance.database;
      await db.update(
        'visitas',
        {'sincronizado': 1},
        where: 'id = ?',
        whereArgs: [localId],
      );
      print('✅ [VisitaRepository] estado de visita $localId sincronizado');
    } catch (e) {
      print('❌ [VisitaRepository] error marcando sincronizada visita $localId: $e');
    }
  }

  static Future<void> _onScheduleCreated(
    Map<String, dynamic> operation,
    String responseBody,
  ) async {
    final localId = operation['entity_local_id']?.toString();
    if (localId == null) return;
    try {
      final decoded = jsonDecode(responseBody);
      final serverId = decoded is Map<String, dynamic>
          ? decoded['id']?.toString()
          : null;
      if (serverId == null) {
        print('⚠️ [VisitaRepository] respuesta sin id de agenda para $localId');
        return;
      }
      await DatabaseHelper.instance.registrarIdMapping(
        entityType: scheduleEntityType,
        localId: localId,
        serverId: serverId,
      );
      print('✅ [VisitaRepository] agenda $localId → server_id $serverId');
    } catch (e) {
      print('❌ [VisitaRepository] error mapeando agenda $localId: $e');
    }
  }

  /// Obtiene todas las visitas guardadas localmente sin filtros
  Future<List<VisitaModel>> getVisitasLocales() async {
    final db = await _repo.getListLocal<VisitaModel>(
      table: 'visitas',
      orderBy: 'COALESCE(completed_at, visit_date_from) DESC, visit_date_from DESC',
      fromJson: (json) => VisitaModel.fromJson(json),
    );
    return db;
  }

  /// Obtiene las visitas guardadas localmente con filtro de fechas
  Future<List<VisitaModel>> getMisVisitas({
    required String dateFrom,
    required String dateTo,
    int page = 1,
    int limit = 25,
  }) async {
    final db = await _repo.rawQuery(
      '''SELECT * FROM visitas 
         WHERE visit_date_from >= ? 
         AND visit_date_to <= ? 
         ORDER BY COALESCE(completed_at, visit_date_from) DESC, visit_date_from DESC 
         LIMIT ? OFFSET ?''',
      [dateFrom, dateTo, limit, (page - 1) * limit],
    );
    return db.map((row) => VisitaModel.fromJson(row)).toList();
  }

  /// Obtiene las visitas del mes actual
  Future<List<VisitaModel>> getVisitasMesActual() async {
    final now = DateTime.now();
    final firstDay = DateTime(now.year, now.month, 1);
    final lastDay = DateTime(now.year, now.month + 1, 0);

    return getMisVisitas(
      dateFrom: _formatDate(firstDay),
      dateTo: _formatDate(lastDay),
    );
  }

  /// Obtiene una visita por ID
  Future<VisitaModel?> getVisitaById(String id) async {
    return _repo.getById<VisitaModel>(
      table: 'visitas',
      id: id,
      fromJson: (json) => VisitaModel.fromJson(json),
    );
  }

  /// Guarda una lista de visitas en SQLite
  Future<void> guardarVisitas(List<VisitaModel> visitas) async {
    for (var visita in visitas) {
      await _repo.insert(
        table: 'visitas',
        data: visita.toJson(),
        id: visita.id,
      );
    }
  }

  /// Obtiene visitas por estado (PENDING, COMPLETED)
  Future<List<VisitaModel>> getVisitasPorEstado(String estado) async {
    return _repo.getList<VisitaModel>(
      table: 'visitas',
      where: 'status = ?',
      whereArgs: [estado],
      orderBy: 'COALESCE(completed_at, visit_date_from) DESC, visit_date_from DESC',
      fromJson: (json) => VisitaModel.fromJson(json),
    );
  }

  /// Cuenta visitas pendientes
  Future<int> contarVisitasPendientes() async {
    final result = await _repo.rawQuery(
      "SELECT COUNT(*) as total FROM visitas WHERE status = 'PENDING'",
    );
    return result.isNotEmpty ? (result.first['total'] as int?) ?? 0 : 0;
  }

  /// Cuenta visitas completadas
  Future<int> contarVisitasCompletadas() async {
    final result = await _repo.rawQuery(
      "SELECT COUNT(*) as total FROM visitas WHERE status = 'COMPLETED'",
    );
    return result.isNotEmpty ? (result.first['total'] as int?) ?? 0 : 0;
  }

  /// Actualiza el estado de una visita
  Future<bool> actualizarEstado(String id, String estado) async {
    final result = await _repo.update(
      table: 'visitas',
      data: {
        'status': estado,
        'completed_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    return result > 0;
  }

  /// Cuenta visitas canceladas por categoría de motivo, de mayor a menor
  /// frecuencia. Las filas con `cancel_reason_code` null (canceladas antes
  /// de esta versión, sin categoría) se agrupan bajo 'SIN_CATEGORIA'.
  Future<List<MapEntry<String, int>>> contarMotivosCancelacion() async {
    final result = await _repo.rawQuery(
      '''SELECT COALESCE(cancel_reason_code, 'SIN_CATEGORIA') AS codigo, COUNT(*) AS total
         FROM visitas
         WHERE status = 'CANCELLED'
         GROUP BY codigo
         ORDER BY total DESC''',
    );
    return result
        .map((row) => MapEntry(row['codigo'] as String, (row['total'] as int?) ?? 0))
        .toList();
  }

  /// Elimina visitas completadas
  Future<int> limpiarCompletadas() async {
    return await _repo.delete(
      table: 'visitas',
      where: "status = 'COMPLETED'",
      whereArgs: [],
    );
  }

  /// Cancela una visita programada, actualizando SQLite y sincronizando con la API.
  ///
  /// [motivoCodigo] es la categoría elegida (ver [VisitaModel.motivosCancelacion]),
  /// [motivoNota] es la explicación en texto libre — ambos obligatorios, y al
  /// menos una foto de evidencia ([foto1Path] o [foto2Path]) es requerida por
  /// el llamador (se valida en la UI, no aquí, para dar feedback inmediato).
  Future<bool> cancelarVisita(
    String id, {
    required String motivoCodigo,
    required String motivoNota,
    String? foto1Path,
    String? foto2Path,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final db = await DatabaseHelper.instance.database;

    final rows = await db.query('visitas', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return false;
    final visitaRow = rows.first;

    final motivoLabel = VisitaModel.motivosCancelacion[motivoCodigo] ?? motivoCodigo;
    final notaExistente = visitaRow['notes']?.toString().trim() ?? '';
    final motivoCompleto = '[CANCELADA] $motivoLabel: $motivoNota';
    final nuevaNota = notaExistente.isEmpty
        ? motivoCompleto
        : '$notaExistente\n$motivoCompleto';

    // 1. Actualizar localmente de inmediato
    await db.update(
      'visitas',
      {
        'status': 'CANCELLED',
        'notes': nuevaNota,
        'cancel_reason_code': motivoCodigo,
        'cancel_reason_note': motivoNota,
        'cancel_photo_1_path': foto1Path,
        'cancel_photo_2_path': foto2Path,
        'sincronizado': 0,
        'updated_at': nowIso,
      },
      where: 'id = ?',
      whereArgs: [id],
    );

    // Evidencia fotográfica: se sube al servidor genérico de imágenes
    // (mismo endpoint que fotos de visita/cliente) solo para que quede
    // respaldada y auditable; no se referencia en el payload de estado
    // porque ese endpoint no tiene campos para fotos — si falla la subida
    // (sin conexión, etc.) la foto igual queda accesible localmente.
    if (foto1Path != null && foto1Path.isNotEmpty) {
      final photo1Id = await ImageUploadService.instance.subirFoto(
        localPath: foto1Path,
        ownerType: 'visit_cancellation',
        ownerId: id,
      );
      if (photo1Id != null) {
        await db.update('visitas', {'cancel_photo_1_id': photo1Id}, where: 'id = ?', whereArgs: [id]);
      }
    }
    if (foto2Path != null && foto2Path.isNotEmpty) {
      final photo2Id = await ImageUploadService.instance.subirFoto(
        localPath: foto2Path,
        ownerType: 'visit_cancellation',
        ownerId: id,
      );
      if (photo2Id != null) {
        await db.update('visitas', {'cancel_photo_2_id': photo2Id}, where: 'id = ?', whereArgs: [id]);
      }
    }

    // 2. Resolver si tiene server_id (directo o mapeado)
    String? serverId = int.tryParse(id) != null ? id : null;
    serverId ??= await DatabaseHelper.instance.getServerId(scheduleEntityType, id);

    // Si es una visita local ad-hoc que aún está pendiente en la cola de creación:
    if (serverId == null) {
      final pendingCreates = await db.query(
        'pending_operations',
        where: 'entity_local_id = ? AND entity_type = ? AND status = ?',
        whereArgs: [id, scheduleEntityType, 'pending'],
      );
      if (pendingCreates.isNotEmpty) {
        // La agenda nunca llegó a crearse en el backend: marcamos la creación como skipped
        await db.update(
          'pending_operations',
          {
            'status': 'skipped',
            'server_response': '{"skipped": true, "reason": "cancelled_locally_before_push"}',
          },
          where: 'entity_local_id = ? AND entity_type = ?',
          whereArgs: [id, scheduleEntityType],
        );
        await db.update('visitas', {'sincronizado': 1}, where: 'id = ?', whereArgs: [id]);
        print('ℹ️ [VisitaRepository] Visita $id cancelada localmente antes de subir al servidor');
        return true;
      }
    }

    // 3. Sincronizar con el backend
    final salespersonId = await GenericRepository.instance.getUserId();
    String? email;
    String? password;
    if (salespersonId != null) {
      final userLocal = await DatabaseHelper.instance.getUsuario(salespersonId);
      if (userLocal != null) {
        email = userLocal['username'];
        password = userLocal['password'];
      }
    }

    final payload = {
      if (email != null) 'email': email,
      if (password != null) 'password': password,
      'status': 'CANCELLED',
      'notes': nuevaNota,
    };

    // Si conocemos el server_id e intentamos envío directo online:
    final isConnected = await ConnectivityService.instance.isConnected();
    if (isConnected && serverId != null && email != null && password != null) {
      try {
        final res = await _repo.executeRequest(
          method: 'POST',
          endpoint: '/salesperson/auth/schedules/$serverId/status',
          payload: payload,
          timeout: const Duration(seconds: 15),
        );
        if (res.statusCode >= 200 && res.statusCode < 300) {
          await db.update('visitas', {'sincronizado': 1}, where: 'id = ?', whereArgs: [id]);
          print('✅ [VisitaRepository] Visita $id cancelada y sincronizada en servidor');
          return true;
        }
      } catch (e) {
        print('⚠️ [VisitaRepository] Error de red enviando cancelación directa: $e');
      }
    }

    // 4. Si falló la subida online o estamos offline o aún no se conoce el server_id: encolar
    await SyncQueueService.instance.enqueue(
      entityType: scheduleStatusEntityType,
      entityLocalId: id,
      operation: 'cancel',
      httpMethod: 'POST',
      endpoint: serverId != null
          ? '/salesperson/auth/schedules/$serverId/status'
          : '/salesperson/auth/schedules/LOCAL_ID_$id/status',
      payload: payload,
    );
    print('📥 [VisitaRepository] Cancelación de visita $id encolada para sincronizar');

    return true;
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}
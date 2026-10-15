import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'database_helper.dart';
import 'connectivity_service.dart';
import 'sync_service.dart';
import '../repositories/generic_repository.dart';

/// Cola de operaciones offline → API con retry exponencial.
///
/// Flujo:
/// 1. Repositorios llaman a [enqueue] tras escribir en SQLite.
/// 2. [drain] corre periódicamente y al recuperar red:
///    - Toma filas `status='pending'` con `next_retry_at <= now`.
///    - Ejecuta HTTP vía [GenericRepository.executeRequest].
///    - Éxito → `status='success'` + guarda respuesta del servidor.
///    - Fallo → incrementa `attempts`, backoff exponencial, o `failed_permanent` al máximo.
/// 3. 401 dispara re-auth con credenciales locales una vez por drain.
class SyncQueueService {
  static final SyncQueueService instance = SyncQueueService._();
  SyncQueueService._();

  final DatabaseHelper _db = DatabaseHelper.instance;
  final GenericRepository _repo = GenericRepository.instance;
  final ConnectivityService _connectivity = ConnectivityService.instance;

  StreamSubscription<ConnectivityResult>? _connSub;
  Timer? _periodicTimer;
  bool _draining = false;
  bool _drainingUserVisible = false;
  bool _reauthTriedThisDrain = false;

  final StreamController<bool> _syncingController = StreamController<bool>.broadcast();
  Stream<bool> get syncingStream => _syncingController.stream;
  bool get isDraining => _drainingUserVisible;

  /// Callbacks ejecutados tras éxito de push.
  /// Firma: `(operationRow, responseBody) => Future<void>`.
  /// Keyed por `entity_type` para que cada repositorio sólo reciba sus eventos.
  final Map<String, List<Future<void> Function(Map<String, dynamic>, String)>>
      _successHandlers = {};

  void registerSuccessHandler(
    String entityType,
    Future<void> Function(Map<String, dynamic> operation, String responseBody)
        handler,
  ) {
    _successHandlers.putIfAbsent(entityType, () => []).add(handler);
  }

  /// Backoff: 30s, 2m, 8m, 30m, 30m, ... tope 30m.
  static const List<int> _backoffSeconds = [30, 120, 480, 1800];
  static const int _defaultMaxAttempts = 10;
  static const Duration _periodicInterval = Duration(minutes: 2);
  // 15s en vez de los 30s por defecto de executeRequest: el drain es batch
  // en background, no bloquea UI, pero si el servidor está caído cada fila
  // paga este timeout antes de abortar el resto — 15s ya alcanza para
  // distinguir "lento" de "caído" sin duplicar la espera.
  static const Duration _queueRequestTimeout = Duration(seconds: 15);

  /// Listeners para que la UI reaccione a cambios de cola.
  final StreamController<int> _pendingCountController =
      StreamController<int>.broadcast();
  Stream<int> get pendingCountStream => _pendingCountController.stream;

  /// Genera un dedup_key único para la operación (uuid v4 simple).
  /// Se pasa al backend en el body como `client_dedup_key` — si el mismo
  /// key llega dos veces, el backend devuelve la fila existente en vez de
  /// crear un duplicado. Esencial para reintentos tras timeout de red.
  String _newDedupKey() {
    final rand = DateTime.now().microsecondsSinceEpoch;
    final r = rand.toRadixString(16).padLeft(12, '0');
    // 32 hex chars → simula uuid sin dependencia extra.
    final b = List<int>.generate(
      12,
      (i) => (rand ^ (rand >> (i * 3))) & 0xff,
    ).map((n) => n.toRadixString(16).padLeft(2, '0')).join();
    return '$r-$b'.substring(0, 32);
  }

  /// Encola una operación. Devuelve el id local de la operación.
  Future<int> enqueue({
    required String entityType,
    String? entityLocalId,
    required String operation,
    required String httpMethod,
    required String endpoint,
    Map<String, dynamic>? payload,
    int maxAttempts = _defaultMaxAttempts,
  }) async {
    final db = await _db.database;
    final now = DateTime.now().toUtc().toIso8601String();

    // Solo POST necesita idempotency key (crea recursos nuevos).
    // Si el caller no lo puso, generamos uno y lo inyectamos en el payload
    // como `client_dedup_key`. Backend lo lee y bloquea duplicados.
    Map<String, dynamic>? finalPayload = payload;
    if (httpMethod.toUpperCase() == 'POST' && payload != null) {
      finalPayload = Map<String, dynamic>.from(payload);
      finalPayload.putIfAbsent('client_dedup_key', () => _newDedupKey());
    }

    final id = await db.insert('pending_operations', {
      'entity_type': entityType,
      'entity_local_id': entityLocalId,
      'operation': operation,
      'http_method': httpMethod.toUpperCase(),
      'endpoint': endpoint,
      'payload_json': finalPayload == null ? null : jsonEncode(finalPayload),
      'attempts': 0,
      'max_attempts': maxAttempts,
      'next_retry_at': now,
      'status': 'pending',
      'created_at': now,
      'updated_at': now,
    });
    print('📥 [SyncQueue] enqueued #$id $httpMethod $endpoint ($entityType)');
    if (entityType != 'ubicacion') {
      await _emitCount();
    }
    return id;
  }

  /// Inicia drain automático: dispara cuando vuelve la red + timer cada 2 min.
  void start() {
    // Reset de operaciones colgadas por crash: cualquier fila en
    // status='in_progress' al arrancar la app volvió porque la instancia
    // anterior murió a mitad de request. Vuelven a 'pending' para que el
    // próximo drain las reintente (con dedup_key el backend evita duplicar).
    _resetInProgressOnBoot();
    // Auto-resolver cualquier 409 que haya quedado marcado como fallo permanente
    _resolveExistingIdempotentFailures();
    // Reactivar 'ubicacion' que hayan quedado failed_permanent de antes de
    // este cambio — ese tracking nunca debe quedar varado, sigue reintentando.
    _reactivateFailedUbicaciones();

    _connSub ??= _connectivity.onConnectivityChanged.listen((result) {
      // Igual que ConnectivityService.isConnected(): cualquier resultado
      // distinto de `none` cuenta como online (vpn/bluetooth/other también
      // son conexiones reales en dispositivos con VPN o DNS privado). Antes
      // solo se reconocían mobile/wifi/ethernet, así que el auto-sync nunca
      // se disparaba al reconectar en esos dispositivos.
      final online = result != ConnectivityResult.none;
      if (online) {
        print('🔄 [SyncQueue] red recuperada → ejecutarSincronizacionCompleta');
        SyncService.instance.ejecutarSincronizacionCompleta();
      }
    });
    _periodicTimer ??= Timer.periodic(_periodicInterval, (_) => SyncService.instance.intentarSubirDatos());
    // Sincronización inicial al arrancar (si hay red).
    SyncService.instance.ejecutarSincronizacionCompleta();
  }

  Future<void> _resetInProgressOnBoot() async {
    try {
      final db = await _db.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final n = await db.update(
        'pending_operations',
        {'status': 'pending', 'next_retry_at': now, 'updated_at': now},
        where: "status = 'in_progress'",
      );
      if (n > 0) {
        print('♻️  [SyncQueue] reset $n operaciones in_progress colgadas');
      }
    } catch (e) {
      print('⚠️  [SyncQueue] reset in_progress falló: $e');
    }
  }

  Future<void> _reactivateFailedUbicaciones() async {
    try {
      final db = await _db.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final n = await db.update(
        'pending_operations',
        {'status': 'pending', 'next_retry_at': now, 'updated_at': now},
        where: "status = 'failed_permanent' AND entity_type = 'ubicacion'",
      );
      if (n > 0) {
        print('♻️  [SyncQueue] reactivadas $n ubicaciones que habían quedado failed_permanent');
      }
    } catch (e) {
      print('⚠️  [SyncQueue] reactivar ubicaciones falló: $e');
    }
  }

  void stop() {
    _connSub?.cancel();
    _connSub = null;
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  /// Drena operaciones pendientes listas para reintento.
  Future<void> drain({bool force = false}) async {
    if (_draining) return;
    if (!force && !await _connectivity.isConnected()) {
      print('📴 [SyncQueue] offline, skip drain');
      return;
    }
    _draining = true;
    _reauthTriedThisDrain = false;
    bool hasEmittedSyncing = false;
    try {
      final db = await _db.database;
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final rows = await db.query(
        'pending_operations',
        where: "status = 'pending' AND next_retry_at <= ?",
        whereArgs: [nowIso],
        orderBy: 'created_at ASC',
        limit: 50,
      );

      if (rows.isEmpty) {
        print('✅ [SyncQueue] cola vacía');
        return;
      }

      // Solo mostramos estado de sync a la UI si hay operaciones visibles de usuario
      // (el tracking GPS periódico de 'ubicacion' se procesa de forma transparente).
      final hasUserOps = rows.any((r) => r['entity_type'] != 'ubicacion');
      if (hasUserOps) {
        _drainingUserVisible = true;
        _syncingController.add(true);
        hasEmittedSyncing = true;
      }

      print('🔁 [SyncQueue] procesando ${rows.length} operaciones (visibles: $hasUserOps)');
      for (final row in rows) {
        final networkDown = await _processRow(row);
        // Fallo de transporte (timeout/socket), no HTTP: el servidor está
        // inalcanzable, así que las demás filas del batch fallarían igual.
        // Se aborta el resto (quedan 'pending' con su propio backoff) en vez
        // de pagar el timeout completo 50 veces seguidas (hasta 25min).
        if (networkDown) {
          print('📴 [SyncQueue] servidor inalcanzable, abortando resto del batch (${rows.length} - fila actual pendientes)');
          break;
        }
      }
    } catch (e) {
      print('❌ [SyncQueue] drain error: $e');
    } finally {
      _draining = false;
      _drainingUserVisible = false;
      if (hasEmittedSyncing) {
        _syncingController.add(false);
      }
      await _emitCount();
    }
  }

  /// Procesa una fila. Devuelve `true` si el fallo fue de transporte
  /// (timeout/socket) — señal de que el servidor está inalcanzable y no
  /// vale la pena seguir intentando el resto del batch ahora mismo.
  Future<bool> _processRow(Map<String, dynamic> row) async {
    final id = row['id'] as int;
    final method = row['http_method'] as String;
    String endpoint = row['endpoint'] as String;
    final payloadJson = row['payload_json'] as String?;
    final attempts = (row['attempts'] as int?) ?? 0;
    final maxAttempts = (row['max_attempts'] as int?) ?? _defaultMaxAttempts;

    Map<String, dynamic>? payload;
    if (payloadJson != null && payloadJson.isNotEmpty) {
      try {
        payload = jsonDecode(payloadJson) as Map<String, dynamic>;
      } catch (e) {
        await _markFailedPermanent(id, 'payload JSON inválido: $e');
        return false;
      }
    }

    final entityType = row['entity_type'] as String?;

    // Si es visit_schedule, resolver el customer_id real del servidor si vino como ID local
    if (entityType == 'visit_schedule' && payload != null) {
      final rawCustId = payload['customer_id']?.toString();
      if (rawCustId != null) {
        final mappedId = await _db.getServerId('prospecto', rawCustId) ??
            await _db.getServerId('cliente', rawCustId);
        if (mappedId != null && mappedId.isNotEmpty) {
          payload['customer_id'] = mappedId;
        } else {
          try {
            final db = await _db.database;
            final custRows = await db.query(
              'clientes',
              where: 'id = ? OR code_client_profit = ?',
              whereArgs: [rawCustId, rawCustId],
              limit: 1,
            );
            if (custRows.isNotEmpty) {
              final sId = custRows.first['server_id']?.toString();
              final isProspect = custRows.first['is_prospect'] == 1;
              if (sId != null && sId.isNotEmpty && !isProspect) {
                payload['customer_id'] = sId;
              } else if (isProspect || sId == null || sId.isEmpty) {
                print('ℹ️ [SyncQueue] #$id omitiendo auto-agenda en servidor para prospecto/cliente local ($rawCustId); la visita se sincronizará al completarse.');
                await _markSuccess(id, '{"skipped": true, "reason": "local_or_prospect"}');
                return false;
              }
            }
          } catch (_) {}
        }
      }
    }

    // Si es visit_schedule_status y el endpoint tiene ID local, resolver server_id
    if (entityType == 'visit_schedule_status') {
      final entityLocalId = row['entity_local_id']?.toString();
      if (endpoint.contains('LOCAL_ID_') && entityLocalId != null) {
        final serverId = await _db.getServerId('visit_schedule', entityLocalId);
        if (serverId != null && serverId.isNotEmpty) {
          endpoint = endpoint.replaceAll('LOCAL_ID_$entityLocalId', serverId);
        } else {
          print('ℹ️ [SyncQueue] #$id omitiendo actualización de estado de agenda local ($entityLocalId) sin server_id');
          await _markSuccess(id, '{"skipped": true, "reason": "local_schedule_without_server_id"}');
          await _invokeSuccessHandlers(row, '{"skipped": true}');
          return false;
        }
      }
    }

    await _setInProgress(id);

    try {
      final result = await _repo.executeRequest(
        method: method,
        endpoint: endpoint,
        payload: payload,
        timeout: _queueRequestTimeout,
      );

      // 2xx → éxito
      if (result.statusCode >= 200 && result.statusCode < 300) {
        await _markSuccess(id, result.body);
        print('✅ [SyncQueue] #$id $method $endpoint OK (${result.statusCode})');
        await _invokeSuccessHandlers(row, result.body);
        return false;
      }

      // 401 → re-auth y reintento inmediato (una vez por drain)
      if (result.statusCode == 401 && !_reauthTriedThisDrain) {
        _reauthTriedThisDrain = true;
        print('🔑 [SyncQueue] 401 — intentando re-auth');
        final ok = await SyncService.instance.authenticateOnline();
        if (ok) {
          // Reauth exitosa: reintenta inmediato sin gastar un intento.
          await _retryNowWithoutIncrement(id);
          return false;
        }
      }

      // 409 Conflict: Si la acción ya fue registrada en el servidor (ej: asistencia ya marcada hoy),
      // se resuelve como éxito idempotente sin dejar error permanente en rojo.
      if (result.statusCode == 409 && _isIdempotentConflict(row, result.body)) {
        print('🤝 [SyncQueue] #$id $method $endpoint: conflicto 409 resuelto (ya existía en servidor)');
        await _markSuccess(id, result.body);
        await _invokeSuccessHandlers(row, result.body);
        return false;
      }

      // 4xx (no 401) → normalmente fallo permanente, no tiene sentido reintentar.
      // Excepción: 'ubicacion' es tracking GPS que debe llegar sí o sí — nunca
      // se descarta, solo se reintenta con backoff en vez de marcarse fallida.
      final entityType = row['entity_type'] as String?;
      if (result.statusCode >= 400 &&
          result.statusCode < 500 &&
          result.statusCode != 401 &&
          result.statusCode != 408 &&
          result.statusCode != 429 &&
          entityType != 'ubicacion') {
        if (result.statusCode == 404 &&
            (entityType == 'visit_schedule' || entityType == 'visit_schedule_status')) {
          print('ℹ️ [SyncQueue] #$id: el servidor no encontró el registro ($entityType); marcando como resuelto.');
          await _markSuccess(id, '{"skipped": true, "warning": "Recurso no encontrado en servidor"}');
          await _invokeSuccessHandlers(row, '{"skipped": true}');
          return false;
        }
        await _markFailedPermanent(id, 'HTTP ${result.statusCode}: ${result.body}');
        return false;
      }

      // 5xx, 401 sin reauth, 408, 429, o 4xx de 'ubicacion' → backoff
      await _scheduleRetry(
        id,
        attempts,
        maxAttempts,
        'HTTP ${result.statusCode}: ${_truncate(result.body, 200)}',
        entityType: entityType,
      );
      return false;
    } catch (e) {
      // Timeout/red → backoff
      await _scheduleRetry(id, attempts, maxAttempts, e.toString(), entityType: row['entity_type'] as String?);
      // TimeoutException / SocketException / ClientException (conexión rechazada,
      // DNS falló, host inalcanzable) → fallo de transporte: el servidor no
      // respondió, así que el resto del batch fallaría igual. Se le avisa a
      // drain() para que corte el batch en vez de pagar el timeout completo
      // en cada una de las filas restantes.
      final msg = e.toString();
      final isTransportFailure = msg.contains('TimeoutException') ||
          msg.contains('SocketException') ||
          msg.contains('ClientException') ||
          msg.contains('Connection') ||
          msg.contains('Failed host lookup');
      return isTransportFailure;
    }
  }

  Future<void> _invokeSuccessHandlers(
    Map<String, dynamic> row,
    String responseBody,
  ) async {
    final entityType = row['entity_type'] as String?;
    if (entityType == null) return;
    final handlers = _successHandlers[entityType];
    if (handlers == null || handlers.isEmpty) return;
    for (final handler in handlers) {
      try {
        await handler(row, responseBody);
      } catch (e) {
        print('❌ [SyncQueue] success handler error ($entityType): $e');
      }
    }
  }

  Future<void> _setInProgress(int id) async {
    final db = await _db.database;
    await db.update(
      'pending_operations',
      {
        'status': 'in_progress',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> _markSuccess(int id, String responseBody) async {
    final db = await _db.database;
    await db.update(
      'pending_operations',
      {
        'status': 'success',
        'server_response': responseBody,
        'last_error': null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> _markFailedPermanent(int id, String error) async {
    final db = await _db.database;
    await db.update(
      'pending_operations',
      {
        'status': 'failed_permanent',
        'last_error': _truncate(error, 1000),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    print('💀 [SyncQueue] #$id permanent fail: $error');
  }

  Future<void> _retryNowWithoutIncrement(int id) async {
    final db = await _db.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'pending_operations',
      {
        'status': 'pending',
        'next_retry_at': now,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> _scheduleRetry(
    int id,
    int currentAttempts,
    int maxAttempts,
    String error, {
    String? entityType,
  }) async {
    final db = await _db.database;
    final nextAttempt = currentAttempts + 1;
    // 'ubicacion' es tracking GPS que debe llegar sí o sí — nunca se marca
    // fallido permanente, sigue reintentando indefinido al backoff tope.
    if (nextAttempt >= maxAttempts && entityType != 'ubicacion') {
      await _markFailedPermanent(id, 'max attempts: $error');
      return;
    }
    final delaySec = _backoffSeconds[
        nextAttempt.clamp(0, _backoffSeconds.length - 1)];
    final nextRetry = DateTime.now().toUtc().add(Duration(seconds: delaySec));
    await db.update(
      'pending_operations',
      {
        'status': 'pending',
        'attempts': nextAttempt,
        'next_retry_at': nextRetry.toIso8601String(),
        'last_error': _truncate(error, 1000),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    print('⏳ [SyncQueue] #$id retry $nextAttempt/$maxAttempts en ${delaySec}s');
  }

  Future<void> _emitCount() async {
    try {
      _pendingCountController.add(await countPending());
    } catch (_) {}
  }

  /// Cantidad de operaciones aún por sincronizar visibles para el usuario.
  ///
  /// Por defecto excluye 'ubicacion' para que el tracking GPS periódico sea
  /// 100% invisible para el usuario (no altera contadores ni banners).
  Future<int> countPending({bool includeLocation = false}) async {
    final db = await _db.database;
    final where = includeLocation
        ? "status IN ('pending', 'in_progress')"
        : "status IN ('pending', 'in_progress') AND entity_type != 'ubicacion'";
    final result = await db.rawQuery(
      "SELECT COUNT(*) AS c FROM pending_operations WHERE $where",
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Operaciones fallidas permanentes (para UI de revisión manual).
  ///
  /// Excluye 'ubicacion': es tracking GPS que ya no se marca fallido
  /// permanente (ver [_scheduleRetry]), pero filas viejas de antes de ese
  /// cambio pueden seguir en la tabla — no deben salir en el banner de
  /// errores que ve el vendedor, ese tracking sigue reintentando solo.
  Future<List<Map<String, dynamic>>> getFailedPermanent({int limit = 100}) async {
    final db = await _db.database;
    return db.query(
      'pending_operations',
      where: "status = 'failed_permanent' AND entity_type != 'ubicacion'",
      orderBy: 'updated_at DESC',
      limit: limit,
    );
  }

  /// Reintenta una operación fallida permanente (reset).
  Future<void> retryFailed(int id) async {
    final db = await _db.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'pending_operations',
      {
        'status': 'pending',
        'attempts': 0,
        'next_retry_at': now,
        'last_error': null,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    await _emitCount();
    drain();
  }

  /// Descarta / elimina una operación fallida permanente.
  Future<void> dismissFailed(int id) async {
    final db = await _db.database;
    await db.delete(
      'pending_operations',
      where: 'id = ?',
      whereArgs: [id],
    );
    print('🗑️ [SyncQueue] #$id descartada de la cola');
    await _emitCount();
  }

  /// Descarta todas las operaciones fallidas permanentes.
  Future<int> dismissAllFailed() async {
    final db = await _db.database;
    final count = await db.delete(
      'pending_operations',
      where: "status = 'failed_permanent'",
    );
    print('🗑️ [SyncQueue] $count operaciones fallidas descartadas');
    await _emitCount();
    return count;
  }

  /// Comprueba si un error 409 es un conflicto idempotente (el servidor ya tiene el registro).
  bool _isIdempotentConflict(Map<String, dynamic> row, String responseBody) {
    final entityType = (row['entity_type'] as String?)?.toLowerCase();
    final bodyLower = responseBody.toLowerCase();
    if (entityType == 'asistencia') {
      return bodyLower.contains('ya marcaste') ||
          bodyLower.contains('conflict') ||
          bodyLower.contains('already');
    }
    if (entityType == 'ubicacion') {
      return true;
    }
    if (bodyLower.contains('already exists') ||
        bodyLower.contains('duplicat') ||
        bodyLower.contains('ya existe')) {
      return true;
    }
    return false;
  }

  /// Auto-resuelve fallos previos con 409 que hayan quedado como failed_permanent,
  /// y limpia agendas fallidas por "Cliente no encontrado" para no bloquear la UI.
  Future<void> _resolveExistingIdempotentFailures() async {
    try {
      final db = await _db.database;
      final rows = await db.query(
        'pending_operations',
        where: "status = 'failed_permanent'",
      );
      for (final row in rows) {
        final error = (row['last_error'] as String?) ?? '';
        final entityType = (row['entity_type'] as String?) ?? '';
        final id = row['id'] as int;
        if (_isIdempotentConflict(row, error)) {
          print('🧹 [SyncQueue] Auto-resolviendo error 409 previo en operación #$id');
          await _markSuccess(id, error);
          await _invokeSuccessHandlers(row, error);
        } else if (entityType == 'visit_schedule' &&
            (error.contains('Cliente no encontrado') || error.contains('404'))) {
          print('🧹 [SyncQueue] Eliminando auto-agenda fallida previa con 404 en operación #$id');
          await db.delete('pending_operations', where: 'id = ?', whereArgs: [id]);
        }
      }
      await _emitCount();
    } catch (e) {
      print('⚠️ [SyncQueue] error resolviendo fallos previos: $e');
    }
  }

  /// Borra operaciones exitosas anteriores a [keepDays] días.
  Future<int> purgeOldSuccessful({int keepDays = 7}) async {
    final db = await _db.database;
    final limit = DateTime.now()
        .toUtc()
        .subtract(Duration(days: keepDays))
        .toIso8601String();
    final deleted = await db.delete(
      'pending_operations',
      where: "status = 'success' AND updated_at < ?",
      whereArgs: [limit],
    );
    if (deleted > 0) {
      print('🧹 [SyncQueue] purgadas $deleted operaciones exitosas');
    }
    return deleted;
  }

  String _truncate(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);

  void dispose() {
    stop();
    _pendingCountController.close();
    _syncingController.close();
  }
}

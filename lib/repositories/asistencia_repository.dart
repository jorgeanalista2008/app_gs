import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../core/env.dart';
import '../services/connectivity_service.dart';
import '../services/database_helper.dart';
import '../services/auth_service.dart';
import '../services/sync_queue_service.dart';
import '../services/location_service.dart';

enum TipoAsistencia { entrada, salida }

extension TipoAsistenciaX on TipoAsistencia {
  String get apiValue => this == TipoAsistencia.entrada ? 'ENTRADA' : 'SALIDA';
  String get label => this == TipoAsistencia.entrada ? 'Entrada' : 'Salida';
}

class AsistenciaDia {
  final Map<String, dynamic>? entrada;
  final Map<String, dynamic>? salida;

  const AsistenciaDia({this.entrada, this.salida});

  bool get tieneEntrada => entrada != null;
  bool get tieneSalida => salida != null;
  bool get jornadaCompleta => tieneEntrada && tieneSalida;

  /// Qué le toca marcar ahora — null si ya cerró la jornada.
  TipoAsistencia? get siguiente {
    if (!tieneEntrada) return TipoAsistencia.entrada;
    if (!tieneSalida) return TipoAsistencia.salida;
    return null;
  }
}

/// Una jornada completa (entrada + salida del mismo `local_day`), para
/// mostrar el historial agrupado por día en vez de marcas sueltas.
class JornadaDia {
  final String localDay;
  final Map<String, dynamic>? entrada;
  final Map<String, dynamic>? salida;

  const JornadaDia({required this.localDay, this.entrada, this.salida});

  bool get tieneEntrada => entrada != null;
  bool get tieneSalida => salida != null;

  Duration? get duracion {
    final e = DateTime.tryParse(entrada?['recorded_at']?.toString() ?? '');
    final s = DateTime.tryParse(salida?['recorded_at']?.toString() ?? '');
    if (e == null || s == null) return null;
    final d = s.difference(e);
    return d.isNegative ? null : d;
  }

  String get duracionTexto {
    final d = duracion;
    if (d == null) return tieneSalida ? '—' : 'En curso';
    return '${d.inHours}h ${d.inMinutes % 60}m';
  }
}

/// Marcaje de jornada del vendedor foráneo.
///
/// Offline-first a propósito: la marca se guarda SIEMPRE en SQLite primero y
/// se encola para subir. Un vendedor que arranca su ruta sin señal a las 8am
/// no puede quedarse sin marcar — la hora que vale es la del dispositivo
/// (`recorded_at`), no la de llegada al servidor.
class AsistenciaRepository {
  static final AsistenciaRepository instance = AsistenciaRepository._();
  AsistenciaRepository._();

  final DatabaseHelper _db = DatabaseHelper.instance;
  final AuthService _auth = AuthService.instance;
  final _uuid = const Uuid();

  static const String _entityType = 'asistencia';

  /// Marca la asistencia local como sincronizada cuando la cola confirma el
  /// push. Sin esto la marca se sube bien pero la UI sigue mostrando el ícono
  /// de "pendiente de subir" para siempre. Llamar una vez desde main.dart.
  static void registerSyncHandlers() {
    SyncQueueService.instance.registerSuccessHandler(
      _entityType,
      _onAsistenciaPushSuccess,
    );
  }

  static Future<void> _onAsistenciaPushSuccess(
    Map<String, dynamic> operation,
    String responseBody,
  ) async {
    final localId = operation['entity_local_id']?.toString();
    if (localId == null) return;

    String? serverId;
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is Map<String, dynamic>) {
        final data = decoded['data'] is Map<String, dynamic>
            ? decoded['data'] as Map<String, dynamic>
            : decoded;
        serverId = data['id']?.toString();
      }
    } catch (_) {}

    try {
      final db = await DatabaseHelper.instance.database;
      await db.update(
        'asistencia',
        {'sincronizado': 1, if (serverId != null) 'server_id': serverId},
        where: 'id = ?',
        whereArgs: [localId],
      );
    } catch (e) {
      print('⚠️ [Asistencia] no se pudo marcar como sincronizada: $e');
    }
  }

  /// Día local (America/Caracas, UTC-4) — mismo criterio que el backend,
  /// para que una marca de las 7:58am no caiga en el día anterior.
  String _localDay(DateTime utc) {
    final local = utc.subtract(const Duration(hours: 4));
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  Future<AsistenciaDia> getHoy() async {
    try {
      final db = await _db.database;
      final userId = _auth.userId;
      final hoy = _localDay(DateTime.now().toUtc());

      final rows = await db.query(
        'asistencia',
        where: 'user_id = ? AND local_day = ?',
        whereArgs: [userId, hoy],
        orderBy: 'recorded_at ASC',
      );

      Map<String, dynamic>? entrada;
      Map<String, dynamic>? salida;
      for (final r in rows) {
        if (r['tipo'] == 'ENTRADA') entrada ??= r;
        if (r['tipo'] == 'SALIDA') salida ??= r;
      }

      return AsistenciaDia(entrada: entrada, salida: salida);
    } catch (e) {
      print('❌ [Asistencia] Error leyendo asistencia de hoy: $e');
      return const AsistenciaDia();
    }
  }

  /// Marca entrada o salida. Devuelve null si se guardó bien, o el mensaje
  /// de error si la marca no era válida (doble entrada, salida sin entrada).
  Future<String?> marcar(TipoAsistencia tipo) async {
    final userId = _auth.userId;
    if (userId == null) return 'No hay sesión activa';

    final hoy = await getHoy();
    if (tipo == TipoAsistencia.entrada && hoy.tieneEntrada) {
      return 'Ya marcaste tu entrada hoy';
    }
    if (tipo == TipoAsistencia.salida && !hoy.tieneEntrada) {
      return 'Debes marcar entrada antes de la salida';
    }
    if (tipo == TipoAsistencia.salida && hoy.tieneSalida) {
      return 'Ya marcaste tu salida hoy';
    }

    final ahora = DateTime.now().toUtc();
    final localId = _uuid.v4();

    // La ubicación es un extra: si el GPS tarda o falla, la marca igual se
    // guarda — perder el marcaje de jornada por no tener fix sería peor.
    double? lat;
    double? lng;
    try {
      final pos = await LocationService.getCurrentLocation();
      lat = pos?.latitude;
      lng = pos?.longitude;
    } catch (_) {}

    try {
      final db = await _db.database;
      await db.insert('asistencia', {
        'id': localId,
        'user_id': userId,
        'tipo': tipo.apiValue,
        'recorded_at': ahora.toIso8601String(),
        'local_day': _localDay(ahora),
        'lat': lat,
        'lng': lng,
        'sincronizado': 0,
        'created_at': ahora.toIso8601String(),
      });

      final userLocal = await _db.getUsuario(userId);
      await SyncQueueService.instance.enqueue(
        entityType: 'asistencia',
        entityLocalId: localId,
        operation: 'create',
        httpMethod: 'POST',
        endpoint: '/salesperson/auth/attendance',
        payload: {
          'email': userLocal?['username'],
          'password': userLocal?['password'],
          'type': tipo.apiValue,
          'recorded_at': ahora.toIso8601String(),
          if (lat != null) 'latitude': lat,
          if (lng != null) 'longitude': lng,
        },
      );

      print('✅ [Asistencia] ${tipo.label} marcada: ${ahora.toIso8601String()}');
      return null;
    } catch (e) {
      print('❌ [Asistencia] Error marcando ${tipo.label}: $e');
      return 'No se pudo guardar la marca: $e';
    }
  }

  /// Historial local para que el vendedor revise sus jornadas.
  Future<List<Map<String, dynamic>>> getHistorial({int dias = 180}) async {
    try {
      final db = await _db.database;
      final desde = _localDay(
        DateTime.now().toUtc().subtract(Duration(days: dias)),
      );
      return await db.query(
        'asistencia',
        where: 'user_id = ? AND local_day >= ?',
        whereArgs: [_auth.userId, desde],
        orderBy: 'recorded_at DESC',
      );
    } catch (e) {
      print('❌ [Asistencia] Error leyendo historial: $e');
      return [];
    }
  }

  /// Descarga el historial de asistencia del servidor y lo mezcla con el
  /// local — sin esto, el historial se pierde para siempre si el
  /// dispositivo se resetea o se reinstala la app (hasta ahora solo se
  /// subían marcas, nunca se bajaban). Dedupe por `server_id`: si ya existe
  /// localmente, se ignora; si no, se inserta como ya sincronizada.
  ///
  /// Endpoint real: `POST /salesperson/auth/attendance/history` (agregado
  /// en gsolsumed_backend esta sesión, verificado contra el backend real
  /// corriendo localmente — response: lista de
  /// `{id, user_id, user_name, type, recorded_at, latitude, longitude, device_id}`,
  /// ordenada `recorded_at DESC`).
  Future<int> descargarHistorialDesdeServidor({int dias = 180}) async {
    if (!await ConnectivityService.instance.isConnected()) return 0;
    final userId = _auth.userId;
    if (userId == null) return 0;

    final userLocal = await _db.getUsuario(userId);
    final email = userLocal?['username'];
    final password = userLocal?['password'];
    if (email == null || password == null) return 0;

    try {
      final dateFrom = DateTime.now().toUtc().subtract(Duration(days: dias));
      final uri = Uri.parse('${Env.apiBaseUrl}/salesperson/auth/attendance/history');
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email,
              'password': password,
              'date_from': dateFrom.toIso8601String().substring(0, 10),
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        print('⚠️ [Asistencia] historial servidor status ${response.statusCode}: ${response.body}');
        return 0;
      }

      final decoded = jsonDecode(response.body);
      final List registros = decoded is List
          ? decoded
          : (decoded is Map && decoded['data'] is List ? decoded['data'] as List : const []);
      if (registros.isEmpty) return 0;

      final db = await _db.database;
      int nuevos = 0;
      for (final r in registros) {
        if (r is! Map) continue;
        final serverId = r['id']?.toString();
        if (serverId == null) continue;

        final existente = await db.query('asistencia', where: 'server_id = ?', whereArgs: [serverId], limit: 1);
        if (existente.isNotEmpty) continue;

        final tipoRaw = (r['type'] ?? r['tipo'])?.toString().toUpperCase();
        if (tipoRaw != 'ENTRADA' && tipoRaw != 'SALIDA') continue;
        final recordedAt = (r['recorded_at'] ?? r['recordedAt'])?.toString();
        if (recordedAt == null) continue;
        final recordedDt = DateTime.tryParse(recordedAt);
        if (recordedDt == null) continue;

        final lat = _toDouble(r['latitude'] ?? r['lat']);
        final lng = _toDouble(r['longitude'] ?? r['lng']);

        await db.insert('asistencia', {
          'id': _uuid.v4(),
          'user_id': userId,
          'tipo': tipoRaw,
          'recorded_at': recordedDt.toUtc().toIso8601String(),
          'local_day': _localDay(recordedDt.toUtc()),
          'lat': lat,
          'lng': lng,
          'sincronizado': 1,
          'server_id': serverId,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        nuevos++;
      }
      if (nuevos > 0) print('✅ [Asistencia] $nuevos marcas importadas del historial del servidor');
      return nuevos;
    } catch (e) {
      print('❌ [Asistencia] error descargando historial del servidor: $e');
      return 0;
    }
  }

  double? _toDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  /// Historial agrupado por día — una `JornadaDia` por `local_day` en vez
  /// de filas sueltas de entrada/salida, para mostrar el par junto con su
  /// duración en la UI.
  Future<List<JornadaDia>> getHistorialAgrupado({int dias = 180}) async {
    final filas = await getHistorial(dias: dias);
    final porDia = <String, JornadaDia>{};
    for (final fila in filas) {
      final dia = fila['local_day'].toString();
      final actual = porDia[dia] ?? JornadaDia(localDay: dia);
      porDia[dia] = JornadaDia(
        localDay: dia,
        entrada: fila['tipo'] == 'ENTRADA' ? fila : actual.entrada,
        salida: fila['tipo'] == 'SALIDA' ? fila : actual.salida,
      );
    }
    final lista = porDia.values.toList()
      ..sort((a, b) => b.localDay.compareTo(a.localDay));
    return lista;
  }
}

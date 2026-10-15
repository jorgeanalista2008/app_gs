import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import 'auth_service.dart';
import 'database_helper.dart';
import 'device_identity_service.dart';
import 'device_state_service.dart';
import 'sync_queue_service.dart';

/// Registra la ubicación del usuario cada 1 minuto mientras haya sesión.
/// - Android: usa `getPositionStream` con un servicio en primer plano
///   para seguir emitiendo con la app en segundo plano o cerrada.
/// - iOS: usa `AppleSettings.allowBackgroundLocationUpdates` (requiere el
///   modo `location` en Info.plist + permiso `always`).
/// - Web / desktop: fallback con `Timer.periodic` + `getCurrentPosition`.
///
/// Cada muestra se persiste en la tabla `ubicaciones` y se encola para push
/// (`POST /ubicaciones`) vía [SyncQueueService].
class LocationTrackingService {
  LocationTrackingService._();
  static final LocationTrackingService instance = LocationTrackingService._();

  static const Duration interval = Duration(minutes: 1);
  static const Duration watchdogInterval = Duration(minutes: 3);
  static const Duration staleThreshold = Duration(minutes: 3);
  static const String _syncEndpoint = '/ubicaciones';
  static const String _entityType = 'ubicacion';

  final _uuid = const Uuid();
  StreamSubscription<Position>? _sub;
  StreamSubscription<ServiceStatus>? _serviceStatusSub;
  Timer? _fallbackTimer;
  Timer? _watchdogTimer;
  bool _starting = false;
  DateTime? _lastSavedAt;
  bool? _lastGpsEnabled;
  Position? _lastKnownPosition;

  bool get isRunning => _sub != null || _fallbackTimer != null;

  /// Registra handler para marcar la ubicación como sincronizada tras push OK.
  /// Llamar una vez en main.dart al arrancar la app.
  static void registerSyncHandlers() {
    SyncQueueService.instance.registerSuccessHandler(
      _entityType,
      _onUbicacionPushSuccess,
    );
  }

  static Future<void> _onUbicacionPushSuccess(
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
      await DatabaseHelper.instance
          .marcarUbicacionSincronizada(localId, serverId: serverId);
    } catch (e) {
      print('❌ [LocationTracking] no se pudo marcar sync: $e');
    }
  }

  Future<void> start() async {
    // 1. Escuchar cambios de estado del GPS (activado / desactivado) en tiempo real
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        _serviceStatusSub ??= Geolocator.getServiceStatusStream().listen(
          (status) {
            final isEnabled = (status == ServiceStatus.enabled);
            _onGpsStatusChanged(isEnabled);
          },
          onError: (e) => print('❌ [LocationTracking] stream estado GPS error: $e'),
          cancelOnError: false,
        );
      } catch (e) {
        print('❌ [LocationTracking] no se pudo suscribir a getServiceStatusStream: $e');
      }
    }

    // 2. Verificar estado actual del GPS al iniciar
    final isGpsOn = await DeviceStateService.isGpsEnabled();
    if (_lastGpsEnabled == null) {
      _lastGpsEnabled = isGpsOn;
      if (!isGpsOn) {
        // Reportar alerta silenciosa inicial si el GPS está apagado
        await _registrarAlertaGps(enabled: false);
      }
    }

    // 3. Watchdog periódico para salud del servicio y detección de suspensión
    _watchdogTimer ??= Timer.periodic(watchdogInterval, (_) => _checkHealth());

    if (isRunning || _starting) return;
    _starting = true;
    try {
      final ok = await _ensurePermissions();
      if (!ok) {
        print('📍 [LocationTracking] permisos insuficientes o GPS apagado, stream en espera');
        return;
      }

      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        _sub = Geolocator.getPositionStream(
          locationSettings: _buildLocationSettings(),
        ).listen(
          _onPosition,
          onError: (e) => print('❌ [LocationTracking] stream error: $e'),
          cancelOnError: false,
        );
        print('📍 [LocationTracking] stream iniciado (intervalo ${interval.inMinutes}m)');
      } else {
        _fallbackTimer = Timer.periodic(interval, (_) async {
          try {
            final pos = await Geolocator.getCurrentPosition(
              desiredAccuracy: LocationAccuracy.high,
            );
            await _onPosition(pos);
          } catch (e) {
            print('❌ [LocationTracking] fallback error: $e');
          }
        });
        print('📍 [LocationTracking] timer fallback iniciado');
      }
    } finally {
      _starting = false;
    }
  }

  /// Maneja transiciones de encendido / apagado del GPS del dispositivo.
  Future<void> _onGpsStatusChanged(bool isEnabled) async {
    if (_lastGpsEnabled == isEnabled) return;
    _lastGpsEnabled = isEnabled;
    print('📡 [LocationTracking] GPS cambió de estado: ${isEnabled ? "ACTIVADO" : "DESACTIVADO"}');

    // Registrar alerta y enviar al sistema (silencioso al usuario)
    await _registrarAlertaGps(enabled: isEnabled);

    if (isEnabled) {
      // Al reactivar GPS, intentar capturar coordenada inmediata
      try {
        final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 15),
        );
        await _onPosition(pos);
      } catch (e) {
        print('⚠️ [LocationTracking] no se pudo capturar posición tras reactivar GPS: $e');
      }

      // Asegurar que el stream esté corriendo si se había detenido
      if (!isRunning) {
        await start();
      }
    }
  }

  /// Registra una alerta de evento de GPS (activado o desactivado) en SQLite
  /// y la encola para sincronizar vía SyncQueueService.
  /// No muestra ningún error ni advertencia al usuario en la UI.
  Future<void> _registrarAlertaGps({required bool enabled}) async {
    try {
      final userId = await _resolveUserId();
      final deviceId = await DeviceIdentityService.instance.deviceId();
      final batteryLevel = await DeviceStateService.getBatteryLevel();
      final isCharging = await DeviceStateService.isCharging();

      // Usar última posición conocida si existe, o consultar la caché nativa
      double lat = _lastKnownPosition?.latitude ?? 0.0;
      double lng = _lastKnownPosition?.longitude ?? 0.0;
      double? accuracy = _lastKnownPosition?.accuracy;
      double? altitude = _lastKnownPosition?.altitude;
      double? speed = _lastKnownPosition?.speed;
      double? heading = _lastKnownPosition?.heading;

      if (lat == 0.0 && lng == 0.0) {
        try {
          final cached = await Geolocator.getLastKnownPosition();
          if (cached != null) {
            lat = cached.latitude;
            lng = cached.longitude;
            accuracy = cached.accuracy;
            altitude = cached.altitude;
            speed = cached.speed;
            heading = cached.heading;
            _lastKnownPosition = cached;
          }
        } catch (_) {}
      }

      final id = _uuid.v4();
      final now = DateTime.now();
      final eventType = enabled ? 'GPS_ACTIVADO' : 'GPS_DESACTIVADO';
      final alertText = enabled ? 'GPS Activado' : 'GPS Desactivado';
      final source = enabled ? 'gps_enabled' : 'gps_disabled';

      final extraDataMap = {
        'event_type': eventType,
        'is_alert': !enabled,
        'alerta': alertText,
        if (batteryLevel != null) 'battery_level': batteryLevel,
        if (isCharging != null) 'is_charging': isCharging,
      };
      final extraDataJson = jsonEncode(extraDataMap);

      await DatabaseHelper.instance.insertarUbicacion(
        id: id,
        userId: userId,
        deviceId: deviceId,
        lat: lat,
        lng: lng,
        accuracy: accuracy,
        altitude: altitude,
        speed: speed,
        heading: heading,
        batteryLevel: batteryLevel,
        isCharging: isCharging,
        extraData: extraDataJson,
        recordedAt: now,
        lugarVisita: false,
        locationSource: source,
      );

      await SyncQueueService.instance.enqueue(
        entityType: _entityType,
        entityLocalId: id,
        operation: 'create',
        httpMethod: 'POST',
        endpoint: _syncEndpoint,
        payload: {
          'id': id,
          if (userId != null) 'user_id': userId,
          'device_id': deviceId,
          'lat': lat,
          'lng': lng,
          if (accuracy != null) 'accuracy': accuracy,
          if (altitude != null) 'altitude': altitude,
          if (speed != null) 'speed': speed,
          if (heading != null) 'heading': heading,
          'battery_level': batteryLevel,
          'is_charging': isCharging,
          'recorded_at': now.toUtc().toIso8601String(),
          'lugar_visita': false,
          'location_source': source,
          'event_type': eventType,
          'is_alert': !enabled,
          'alerta': alertText,
          'extra_data': extraDataMap,
        },
      );

      print('🚨 [LocationTracking] alerta $eventType encolada (bat: $batteryLevel%, charging: $isCharging)');
      unawaited(SyncQueueService.instance.drain(force: false));
    } catch (e) {
      // Totalmente silencioso para la app / usuario
      print('❌ [LocationTracking] error silencioso en _registrarAlertaGps: $e');
    }
  }

  /// Reinicia el stream si no hemos guardado muestras en `staleThreshold`.
  /// Cubre el caso Android en que `getPositionStream` muere (usuario apagó
  /// GPS, error nativo, doze mode) y `_sub` queda vivo pero mudo.
  Future<void> _checkHealth() async {
    // Verificar si el estado del GPS cambió durante suspensión o doze
    final currentGps = await DeviceStateService.isGpsEnabled();
    if (_lastGpsEnabled != null && _lastGpsEnabled != currentGps) {
      await _onGpsStatusChanged(currentGps);
    }

    final now = DateTime.now();
    final stale = _lastSavedAt == null ||
        now.difference(_lastSavedAt!) > staleThreshold;
    if (!stale) return;
    final age = _lastSavedAt == null
        ? 'start'
        : '${now.difference(_lastSavedAt!).inSeconds}s';
    print('🩺 [LocationTracking] stream sin muestras hace $age → reinicio');
    try {
      await _sub?.cancel();
      _sub = null;
      _fallbackTimer?.cancel();
      _fallbackTimer = null;
      // No reseteamos _lastSavedAt: si sigue sin poder capturar, próximo
      // watchdog volverá a reintentar sin generar bucle inmediato.
      await start();
    } catch (e) {
      print('❌ [LocationTracking] watchdog restart error: $e');
    }
  }

  /// Captura la posición actual y la persiste marcada como lugar de visita.
  /// Se dispara desde eventos puntuales (inicio de encuesta, toma de foto),
  /// aparte del muestreo periódico. Devuelve la posición usada o null si
  /// no se pudo capturar.
  Future<Position?> registrarLugarVisita({
    required String visitId,
    String? note,
  }) async {
    final ok = await _ensurePermissions();
    if (!ok) {
      print('📍 [LocationTracking] permisos insuficientes para lugar de visita');
      return null;
    }
    final userId = await _resolveUserId();
    final deviceId = await DeviceIdentityService.instance.deviceId();
    final batteryLevel = await DeviceStateService.getBatteryLevel();
    final isCharging = await DeviceStateService.isCharging();
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.best,
        timeLimit: const Duration(seconds: 20),
      );
      _lastKnownPosition = pos;
      final id = _uuid.v4();
      final recordedAt = pos.timestamp;
      await DatabaseHelper.instance.insertarUbicacion(
        id: id,
        userId: userId,
        deviceId: deviceId,
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        altitude: pos.altitude,
        speed: pos.speed,
        heading: pos.heading,
        batteryLevel: batteryLevel,
        isCharging: isCharging,
        recordedAt: recordedAt,
        lugarVisita: true,
        visitId: visitId,
        locationSource: 'lugar_visita',
      );
      await SyncQueueService.instance.enqueue(
        entityType: _entityType,
        entityLocalId: id,
        operation: 'create',
        httpMethod: 'POST',
        endpoint: _syncEndpoint,
        payload: {
          'id': id,
          if (userId != null) 'user_id': userId,
          'device_id': deviceId,
          'lat': pos.latitude,
          'lng': pos.longitude,
          'accuracy': pos.accuracy,
          'altitude': pos.altitude,
          'speed': pos.speed,
          'heading': pos.heading,
          'battery_level': batteryLevel,
          'is_charging': isCharging,
          'recorded_at': recordedAt.toUtc().toIso8601String(),
          'lugar_visita': true,
          'visit_id': visitId,
          'location_source': 'lugar_visita',
          if (note != null) 'note': note,
        },
      );
      print('📍 [LocationTracking] lugar de visita $visitId → '
          '${pos.latitude},${pos.longitude} (±${pos.accuracy.toStringAsFixed(0)}m, bat: $batteryLevel%)');
      unawaited(SyncQueueService.instance.drain(force: false));
      return pos;
    } catch (e) {
      print('❌ [LocationTracking] error capturando lugar de visita: $e');
      return null;
    }
  }

  /// Guarda una muestra de ubicación explícita (foto, prospecto, etc.).
  /// Devuelve el id local de la ubicación insertada.
  Future<String?> registrarUbicacionEvento({
    required Position pos,
    required DateTime capturedAt,
    required String source,
    String? visitId,
    String? contextId,
  }) async {
    try {
      _lastKnownPosition = pos;
      final userId = await _resolveUserId();
      final deviceId = await DeviceIdentityService.instance.deviceId();
      final batteryLevel = await DeviceStateService.getBatteryLevel();
      final isCharging = await DeviceStateService.isCharging();
      final id = _uuid.v4();
      await DatabaseHelper.instance.insertarUbicacion(
        id: id,
        userId: userId,
        deviceId: deviceId,
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        altitude: pos.altitude,
        speed: pos.speed,
        heading: pos.heading,
        batteryLevel: batteryLevel,
        isCharging: isCharging,
        recordedAt: capturedAt,
        lugarVisita: source == 'foto' || source == 'lugar_visita',
        visitId: visitId,
        locationSource: source,
      );
      await SyncQueueService.instance.enqueue(
        entityType: _entityType,
        entityLocalId: id,
        operation: 'create',
        httpMethod: 'POST',
        endpoint: _syncEndpoint,
        payload: {
          'id': id,
          if (userId != null) 'user_id': userId,
          'device_id': deviceId,
          'lat': pos.latitude,
          'lng': pos.longitude,
          'accuracy': pos.accuracy,
          'altitude': pos.altitude,
          'speed': pos.speed,
          'heading': pos.heading,
          'battery_level': batteryLevel,
          'is_charging': isCharging,
          'recorded_at': capturedAt.toUtc().toIso8601String(),
          'lugar_visita': source == 'foto' || source == 'lugar_visita',
          if (visitId != null) 'visit_id': visitId,
          if (contextId != null) 'context_id': contextId,
          'location_source': source,
        },
      );
      unawaited(SyncQueueService.instance.drain(force: false));
      return id;
    } catch (e) {
      print('❌ [LocationTracking] error registrarUbicacionEvento($source): $e');
      return null;
    }
  }

  Future<String?> _resolveUserId() async {
    final active = AuthService.instance.userId;
    if (active != null) return active;
    return DeviceIdentityService.instance.lastKnownUserId();
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _serviceStatusSub?.cancel();
    _serviceStatusSub = null;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _lastSavedAt = null;
    print('📍 [LocationTracking] detenido');
  }

  LocationSettings _buildLocationSettings() {
    if (!kIsWeb && Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        intervalDuration: interval,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Grupo Solsumed',
          notificationText: 'Servicio en ejecución',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    if (!kIsWeb && Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.other,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: false,
        allowBackgroundLocationUpdates: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
    );
  }

  Future<bool> _ensurePermissions() async {
    if (kIsWeb) return true;
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      print('📍 [LocationTracking] servicio de ubicación desactivado');
      return false;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      return false;
    }
    // whileInUse alcanza para foreground; en Android >= 10, para background
    // real hace falta pedir `always` explícitamente.
    if (perm == LocationPermission.whileInUse && !kIsWeb && Platform.isAndroid) {
      try {
        await Geolocator.requestPermission();
      } catch (_) {}
    }
    return true;
  }

  Future<void> _onPosition(Position pos) async {
    _lastKnownPosition = pos;

    // Geolocator puede emitir varias muestras por intervalo (Android usa
    // intervalDuration como hint, no como garantía). Filtramos a 1/min.
    final now = DateTime.now();
    if (_lastSavedAt != null &&
        now.difference(_lastSavedAt!) <
            interval - const Duration(seconds: 5)) {
      return;
    }

    final userId = await _resolveUserId();
    final deviceId = await DeviceIdentityService.instance.deviceId();
    final batteryLevel = await DeviceStateService.getBatteryLevel();
    final isCharging = await DeviceStateService.isCharging();

    final id = _uuid.v4();
    final recordedAt = pos.timestamp;

    try {
      await DatabaseHelper.instance.insertarUbicacion(
        id: id,
        userId: userId,
        deviceId: deviceId,
        lat: pos.latitude,
        lng: pos.longitude,
        accuracy: pos.accuracy,
        altitude: pos.altitude,
        speed: pos.speed,
        heading: pos.heading,
        batteryLevel: batteryLevel,
        isCharging: isCharging,
        recordedAt: recordedAt,
        locationSource: 'tracking',
      );
      _lastSavedAt = now;

      await SyncQueueService.instance.enqueue(
        entityType: _entityType,
        entityLocalId: id,
        operation: 'create',
        httpMethod: 'POST',
        endpoint: _syncEndpoint,
        payload: {
          'id': id,
          if (userId != null) 'user_id': userId,
          'device_id': deviceId,
          'lat': pos.latitude,
          'lng': pos.longitude,
          'accuracy': pos.accuracy,
          'altitude': pos.altitude,
          'speed': pos.speed,
          'heading': pos.heading,
          'battery_level': batteryLevel,
          'is_charging': isCharging,
          'recorded_at': recordedAt.toUtc().toIso8601String(),
          'lugar_visita': false,
          'location_source': 'tracking',
        },
      );

      print('📍 [LocationTracking] guardado ${pos.latitude},${pos.longitude} '
          '(±${pos.accuracy.toStringAsFixed(0)}m, bat: $batteryLevel%)');

      // Push inmediato: sin esperar los 2 min del timer periódico.
      // fire-and-forget para no bloquear el stream de posiciones.
      unawaited(SyncQueueService.instance.drain(force: false));
    } catch (e) {
      print('❌ [LocationTracking] error al guardar: $e');
    }
  }
}

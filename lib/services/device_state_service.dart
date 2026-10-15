import 'package:battery_plus/battery_plus.dart';
import 'package:geolocator/geolocator.dart';

/// Servicio silencioso para consultar estado del dispositivo (batería, GPS, etc.).
///
/// Diseñado para operar en segundo plano sin lanzar excepciones ni mostrar
/// errores al usuario en caso de que alguna plataforma o hardware no soporte
/// la consulta.
class DeviceStateService {
  DeviceStateService._();
  static final DeviceStateService instance = DeviceStateService._();

  static final Battery _battery = Battery();

  /// Nivel de batería actual (0 - 100) o null si no se puede determinar.
  static Future<int?> getBatteryLevel() async {
    try {
      return await _battery.batteryLevel;
    } catch (_) {
      return null;
    }
  }

  /// Indica si el dispositivo está conectado a un cargador.
  static Future<bool?> isCharging() async {
    try {
      final state = await _battery.batteryState;
      return state == BatteryState.charging || state == BatteryState.full;
    } catch (_) {
      return null;
    }
  }

  /// Verifica si el servicio de localización/GPS está encendido en el dispositivo.
  static Future<bool> isGpsEnabled() async {
    try {
      return await Geolocator.isLocationServiceEnabled();
    } catch (_) {
      return false;
    }
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:app_gs/services/device_state_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeviceStateService Tests', () {
    test('DeviceStateService singleton instance exists', () {
      expect(DeviceStateService.instance, isNotNull);
    });

    test('getBatteryLevel returns an int or null without throwing exceptions', () async {
      final battery = await DeviceStateService.getBatteryLevel();
      // En entorno de prueba donde los channels nativos no están mockeados,
      // debe capturar silenciosamente y devolver null
      expect(battery, anyOf(isNull, isA<int>()));
    });

    test('isCharging returns a bool or null without throwing exceptions', () async {
      final charging = await DeviceStateService.isCharging();
      expect(charging, anyOf(isNull, isA<bool>()));
    });

    test('isGpsEnabled returns a bool without throwing exceptions', () async {
      final gps = await DeviceStateService.isGpsEnabled();
      expect(gps, isA<bool>());
    });
  });
}

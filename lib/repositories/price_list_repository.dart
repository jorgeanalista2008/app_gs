import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/env.dart';
import '../models/price_list_model.dart';
import '../services/auth_service.dart';
import '../services/connectivity_service.dart';

class PriceListRepository {
  PriceListRepository._();
  static final PriceListRepository instance = PriceListRepository._();

  static const Duration _timeout = Duration(seconds: 25);
  static const String _cachePrefix = 'cached_price_list_';

  /// Obtiene los headers con autenticación Bearer JWT
  Future<Map<String, String>> _getHeaders() async {
    final token = await AuthService.instance.getToken();
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  /// Clave de caché por almacén y tipo de precio
  String _getCacheKey(String warehouse, String priceType) =>
      '$_cachePrefix${warehouse}_$priceType';

  /// Consulta la lista de precios desde el servidor con fallback a caché offline
  Future<PriceListResponse?> getPriceList({
    String priceType = '4_PRECIOS',
    String warehouse = '01',
    bool inStockOnly = true,
    bool promoOnly = false,
    String? category,
    String? search,
    bool forceRefresh = false,
  }) async {
    final isOnline = await ConnectivityService.instance.isConnected();

    // 1. Si hay conexión y no está forzado el modo offline, intentar consultar la API
    if (isOnline) {
      try {
        final queryParams = <String, String>{
          'priceType': priceType,
          'warehouse': warehouse,
          'inStockOnly': inStockOnly.toString(),
          if (promoOnly) 'promoOnly': 'true',
          if (category != null && category.isNotEmpty) 'category': category,
          if (search != null && search.isNotEmpty) 'search': search,
          'format': 'json',
        };

        final uri = Uri.parse('${Env.apiBaseUrl}/reports/price-list')
            .replace(queryParameters: queryParams);

        final headers = await _getHeaders();
        final response = await http.get(uri, headers: headers).timeout(_timeout);

        if (response.statusCode == 200) {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic>) {
            // Guardar en caché si es una consulta general (sin búsqueda específica)
            if (search == null || search.isEmpty) {
              await _saveToCache(warehouse, priceType, response.body);
            }
            return PriceListResponse.fromJson(decoded);
          }
        } else {
          print('⚠️ [PriceListRepository] HTTP error ${response.statusCode}: ${response.body}');
        }
      } catch (e) {
        print('❌ [PriceListRepository] Error al obtener lista de precios online: $e');
      }
    }

    // 2. Fallback offline: Cargar la última lista guardada en caché local
    print('📦 [PriceListRepository] Recuperando lista de precios desde caché local...');
    return await _loadFromCache(warehouse, priceType);
  }

  /// Descarga el archivo oficial de Excel (.xlsx) y lo comparte vía WhatsApp o apps del sistema
  Future<String?> downloadAndShareExcel({
    String priceType = '4_PRECIOS',
    String warehouse = '01',
    bool inStockOnly = true,
    bool promoOnly = false,
    String? category,
  }) async {
    final isOnline = await ConnectivityService.instance.isConnected();
    if (!isOnline) {
      throw Exception('Se requiere conexión a internet para generar el archivo Excel');
    }

    final queryParams = <String, String>{
      'format': 'excel',
      'priceType': priceType,
      'warehouse': warehouse,
      'inStockOnly': inStockOnly.toString(),
      if (promoOnly) 'promoOnly': 'true',
      if (category != null && category.isNotEmpty) 'category': category,
    };

    final uri = Uri.parse('${Env.apiBaseUrl}/reports/price-list')
        .replace(queryParameters: queryParams);

    final headers = await _getHeaders();
    final response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 45));

    if (response.statusCode == 200) {
      final bytes = response.bodyBytes;
      final tempDir = await getTemporaryDirectory();

      final now = DateTime.now();
      final dateStr = '${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}';
      String modality = '4 PRECIOS';
      if (priceType == 'CONTADO' || priceType == 'P2') {
        modality = 'CONTADO';
      } else if (priceType == 'CREDITO' || priceType == 'P1') {
        modality = 'CREDITO';
      } else if (priceType == 'P3') {
        modality = 'PRECIO 3';
      } else if (priceType == 'P4') {
        modality = 'PRECIO 4';
      } else if (priceType == 'P3_P4') {
        modality = 'PRECIOS 3 Y 4';
      }
      final fileName = '$dateStr $modality - LISTA DE PRECIOS.xlsx';
      final filePath = '${tempDir.path}/$fileName';

      final file = File(filePath);
      await file.writeAsBytes(bytes, flush: true);

      // Abrir diálogo de compartir nativo (WhatsApp, Telegram, etc.)
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              filePath,
              name: fileName,
              mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
          ],
          text: 'Lista de Precios Grupo Solsumed ($priceType - Almacén $warehouse)',
        ),
      );

      return filePath;
    } else {
      throw Exception('El servidor respondió con código ${response.statusCode}');
    }
  }

  /// Guarda en SharedPreferences el JSON de la lista
  Future<void> _saveToCache(String warehouse, String priceType, String jsonString) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_getCacheKey(warehouse, priceType), jsonString);
    } catch (_) {}
  }

  /// Recupera desde SharedPreferences la última lista guardada
  Future<PriceListResponse?> _loadFromCache(String warehouse, String priceType) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_getCacheKey(warehouse, priceType));
      if (cached != null && cached.isNotEmpty) {
        final decoded = jsonDecode(cached);
        if (decoded is Map<String, dynamic>) {
          return PriceListResponse.fromJson(decoded);
        }
      }
    } catch (_) {}
    return null;
  }
}

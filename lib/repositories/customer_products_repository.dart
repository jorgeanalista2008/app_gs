import 'package:sqflite/sqflite.dart';
import '../models/top_producto_model.dart';
import '../services/connectivity_service.dart';
import '../services/customer_analytics_service.dart';
import '../services/database_helper.dart';

/// Caché local (SQLite) de productos comprados/sugeridos por cliente —
/// pinta de inmediato lo que ya se descargó antes y se actualiza en
/// segundo plano cuando hay conexión, sin bloquear la UI.
class CustomerProductsRepository {
  final CustomerAnalyticsService _analyticsService = CustomerAnalyticsService();

  Future<List<TopProductoModel>> _getCached(String customerId, TopProductoKind kind) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'customer_top_products',
      where: 'customer_id = ? AND kind = ?',
      whereArgs: [customerId, kind.value],
    );
    return rows.map(TopProductoModel.fromDbRow).toList();
  }

  Future<List<TopProductoModel>> getCachedTopProducts(String customerId) =>
      _getCached(customerId, TopProductoKind.top);

  Future<List<TopProductoModel>> getCachedSuggestedProducts(String customerId) =>
      _getCached(customerId, TopProductoKind.suggested);

  /// Descarga top-products/suggested-products de la API y reemplaza la
  /// caché local de ese `customer_id`. Nunca borra si la API falló (ambos
  /// `null`) — la caché previa queda intacta.
  Future<bool> sincronizarProductosCliente({
    required String customerId,
    required String email,
    required String password,
  }) async {
    if (!await ConnectivityService.instance.isConnected()) return false;

    final top = await _analyticsService.getTopProducts(
      customerId: customerId,
      email: email,
      password: password,
      limit: 10,
    );
    final sug = await _analyticsService.getSuggestedProducts(
      customerId: customerId,
      email: email,
      password: password,
    );
    if (top == null && sug == null) return false;

    final db = await DatabaseHelper.instance.database;
    final nowIso = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      if (top != null) {
        await txn.delete('customer_top_products', where: 'customer_id = ? AND kind = ?', whereArgs: [customerId, 'top']);
        for (final p in top) {
          await txn.insert(
            'customer_top_products',
            TopProductoModel.fromApiJson(p, customerId: customerId, kind: TopProductoKind.top).toDbMap()
              ..['last_sync_at'] = nowIso,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      if (sug != null) {
        await txn.delete('customer_top_products', where: 'customer_id = ? AND kind = ?', whereArgs: [customerId, 'suggested']);
        for (final p in sug) {
          await txn.insert(
            'customer_top_products',
            TopProductoModel.fromApiJson(p, customerId: customerId, kind: TopProductoKind.suggested).toDbMap()
              ..['last_sync_at'] = nowIso,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
    return true;
  }
}

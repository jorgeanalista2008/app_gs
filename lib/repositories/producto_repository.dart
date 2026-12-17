import 'package:sqflite/sqflite.dart';
import '../models/product_model.dart';
import '../services/connectivity_service.dart';
import '../services/database_helper.dart';
import 'generic_repository.dart';

class ProductoRepository {
  final GenericRepository _repo = GenericRepository.instance;

  /// Obtiene productos con paginación
  Future<List<ProductoModel>> getProductos({
    int page = 1,
    int limit = 25,
  }) async {
    return _repo.getList<ProductoModel>(
      path: '/product/profit',
      queryParams: {
        'limit': limit.toString(),
        'page': page.toString(),
      },
      nestedKey: 'data',
      fromJson: (json) => ProductoModel.fromJson(json),
    );
  }

  /// Busca productos por descripción, código o categoría
  Future<List<ProductoModel>> buscarProductos(String query) async {
    return _repo.getList<ProductoModel>(
      path: '/product/profit',
      queryParams: {
        'search': query,
        'limit': '50',
      },
      nestedKey: 'data',
      fromJson: (json) => ProductoModel.fromJson(json),
    );
  }

  /// Obtiene un producto por código
  Future<ProductoModel?> getProductoByCodigo(String codigo) async {
    return _repo.getById<ProductoModel>(
      path: '/product/profit/$codigo',
      fromJson: (json) => ProductoModel.fromJson(json),
    );
  }

  /// Catálogo completo guardado en SQLite — lectura instantánea, funciona
  /// offline. `ProductoModel.fromJson` sirve igual para filas de SQLite que
  /// para JSON de API porque las columnas coinciden 1:1 (ver `toJson`).
  Future<List<ProductoModel>> getProductosLocales() {
    return GenericRepository.instance.getListLocal<ProductoModel>(
      table: 'productos',
      orderBy: 'art_des ASC',
      fromJson: (row) => ProductoModel.fromJson(row),
    );
  }

  /// Descarga el catálogo completo de la API (paginado) y lo guarda en
  /// SQLite. Nunca borra la tabla antes de confirmar que llegaron datos —
  /// si falla la red o no hay conexión, la caché local queda intacta.
  ///
  /// Si se confirma que se bajó el catálogo completo (no cortado por
  /// `maxPages`), purga los productos que el servidor ya no devolvió —
  /// de lo contrario quedarían para siempre en la caché local aunque se
  /// hayan descontinuado. Se detecta por `fecha_sync`: cada producto que
  /// sí vino en esta pasada queda marcado con el mismo timestamp, así que
  /// lo que no lo tiene quedó obsoleto. Si la sincronización fue parcial
  /// (se llegó a `maxPages` sin agotar las páginas), no se purga nada para
  /// no borrar productos válidos que no llegaron a descargarse.
  Future<int> sincronizarProductos({int pageSize = 200, int maxPages = 50}) async {
    if (!await ConnectivityService.instance.isConnected()) return 0;

    final todos = <ProductoModel>[];
    bool catalogoCompleto = false;
    for (int page = 1; page <= maxPages; page++) {
      final lote = await getProductos(page: page, limit: pageSize);
      if (lote.isEmpty) {
        catalogoCompleto = true;
        break;
      }
      todos.addAll(lote);
      if (lote.length < pageSize) {
        catalogoCompleto = true;
        break;
      }
    }
    if (todos.isEmpty) return 0;

    final db = await DatabaseHelper.instance.database;
    final nowIso = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      for (final p in todos) {
        await txn.insert(
          'productos',
          p.toJson()..['fecha_sync'] = nowIso,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (catalogoCompleto) {
        await txn.delete('productos', where: 'fecha_sync IS NULL OR fecha_sync != ?', whereArgs: [nowIso]);
      }
    });
    return todos.length;
  }
}
import 'dart:convert';

enum TopProductoKind { top, suggested }

extension TopProductoKindX on TopProductoKind {
  String get value => this == TopProductoKind.top ? 'top' : 'suggested';
}

/// Producto comprado (`top`) o sugerido-no-comprado (`suggested`) de un
/// cliente. Una sola clase para ambos "kinds" porque comparten casi todos
/// los campos — solo difieren en qué métricas vienen pobladas.
class TopProductoModel {
  final String customerId;
  final TopProductoKind kind;
  final String articulo;
  final String? coArt;
  final String marca;
  final double totalUsd;
  final double unidades;
  final int numFacturas;
  final int clientesCompran;
  final double unidadesZona;
  final double precioPromedioUsd;
  final String rawJson;

  const TopProductoModel({
    required this.customerId,
    required this.kind,
    required this.articulo,
    this.coArt,
    this.marca = '',
    this.totalUsd = 0,
    this.unidades = 0,
    this.numFacturas = 0,
    this.clientesCompran = 0,
    this.unidadesZona = 0,
    this.precioPromedioUsd = 0,
    this.rawJson = '{}',
  });

  factory TopProductoModel.fromApiJson(
    Map<String, dynamic> json, {
    required String customerId,
    required TopProductoKind kind,
  }) {
    double toDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
    int toInt(dynamic v) => v is int ? v : int.tryParse(v?.toString() ?? '') ?? 0;

    return TopProductoModel(
      customerId: customerId,
      kind: kind,
      articulo: (json['articulo'] ?? json['co_art'] ?? 'Producto').toString(),
      coArt: json['co_art']?.toString(),
      marca: json['marca']?.toString() ?? '',
      totalUsd: toDouble(json['total_usd']),
      unidades: toDouble(json['unidades']),
      numFacturas: toInt(json['num_facturas']),
      clientesCompran: toInt(json['clientes_compran']),
      unidadesZona: toDouble(json['unidades_zona']),
      precioPromedioUsd: toDouble(json['precio_promedio_usd']),
      rawJson: jsonEncode(json),
    );
  }

  factory TopProductoModel.fromDbRow(Map<String, dynamic> row) {
    return TopProductoModel(
      customerId: row['customer_id']?.toString() ?? '',
      kind: row['kind']?.toString() == 'suggested' ? TopProductoKind.suggested : TopProductoKind.top,
      articulo: row['articulo']?.toString() ?? 'Producto',
      coArt: row['co_art']?.toString(),
      marca: row['marca']?.toString() ?? '',
      totalUsd: (row['total_usd'] as num?)?.toDouble() ?? 0,
      unidades: (row['unidades'] as num?)?.toDouble() ?? 0,
      numFacturas: (row['num_facturas'] as num?)?.toInt() ?? 0,
      clientesCompran: (row['clientes_compran'] as num?)?.toInt() ?? 0,
      unidadesZona: (row['unidades_zona'] as num?)?.toDouble() ?? 0,
      precioPromedioUsd: (row['precio_promedio_usd'] as num?)?.toDouble() ?? 0,
      rawJson: row['raw_json']?.toString() ?? '{}',
    );
  }

  Map<String, dynamic> toDbMap() => {
        'customer_id': customerId,
        'kind': kind.value,
        'articulo': articulo,
        'co_art': coArt,
        'marca': marca,
        'total_usd': totalUsd,
        'unidades': unidades,
        'num_facturas': numFacturas,
        'clientes_compran': clientesCompran,
        'unidades_zona': unidadesZona,
        'precio_promedio_usd': precioPromedioUsd,
        'raw_json': rawJson,
      };
}

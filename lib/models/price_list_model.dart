/// Modelo para la respuesta de Lista de Precios corporativa
class PriceListResponse {
  final PriceListMeta meta;
  final List<PriceListCategory> categories;
  final List<PriceListLine> lines;
  final List<PriceListItem> items;

  PriceListResponse({
    required this.meta,
    required this.categories,
    required this.lines,
    required this.items,
  });

  factory PriceListResponse.fromJson(Map<String, dynamic> json) {
    final metaJson = json['meta'] is Map<String, dynamic>
        ? json['meta'] as Map<String, dynamic>
        : <String, dynamic>{};

    final rawCategories = json['categories'] as List<dynamic>? ?? [];
    final rawLines = json['lines'] as List<dynamic>? ?? [];
    final rawItems = json['items'] as List<dynamic>? ?? [];

    return PriceListResponse(
      meta: PriceListMeta.fromJson(metaJson),
      categories: rawCategories
          .map((c) => PriceListCategory.fromJson(c as Map<String, dynamic>))
          .toList(),
      lines: rawLines
          .map((l) => PriceListLine.fromJson(l as Map<String, dynamic>))
          .toList(),
      items: rawItems
          .map((i) => PriceListItem.fromJson(i as Map<String, dynamic>))
          .toList(),
    );
  }
}

class PriceListMeta {
  final String priceType;
  final String priceTypeLabel;
  final String warehouse;
  final String warehouseName;
  final double bcvRate;
  final String bcvRateDate;
  final int totalItems;
  final int inStockItems;
  final int promoItems;
  final String generatedAt;
  final String razonSocial;
  final String rif;
  final String telefonos;

  PriceListMeta({
    required this.priceType,
    required this.priceTypeLabel,
    required this.warehouse,
    required this.warehouseName,
    required this.bcvRate,
    required this.bcvRateDate,
    required this.totalItems,
    required this.inStockItems,
    required this.promoItems,
    required this.generatedAt,
    required this.razonSocial,
    required this.rif,
    required this.telefonos,
  });

  factory PriceListMeta.fromJson(Map<String, dynamic> json) {
    final company = json['company'] is Map<String, dynamic>
        ? json['company'] as Map<String, dynamic>
        : <String, dynamic>{};

    return PriceListMeta(
      priceType: json['price_type']?.toString() ?? '4_PRECIOS',
      priceTypeLabel: json['price_type_label']?.toString() ?? 'Lista de Precios',
      warehouse: json['warehouse']?.toString() ?? '01',
      warehouseName: json['warehouse_name']?.toString() ?? 'Barquisimeto',
      bcvRate: (json['bcv_rate'] as num?)?.toDouble() ?? 0.0,
      bcvRateDate: json['bcv_rate_date']?.toString() ?? '',
      totalItems: (json['total_items'] as num?)?.toInt() ?? 0,
      inStockItems: (json['in_stock_items'] as num?)?.toInt() ?? 0,
      promoItems: (json['promo_items'] as num?)?.toInt() ?? 0,
      generatedAt: json['generated_at']?.toString() ?? '',
      razonSocial: company['razon_social']?.toString() ?? 'Grupo Solsumed',
      rif: company['rif']?.toString() ?? '',
      telefonos: company['telefonos']?.toString() ?? '',
    );
  }
}

class PriceListCategory {
  final String coCat;
  final String catDes;
  final int count;

  PriceListCategory({
    required this.coCat,
    required this.catDes,
    required this.count,
  });

  factory PriceListCategory.fromJson(Map<String, dynamic> json) {
    return PriceListCategory(
      coCat: json['co_cat']?.toString() ?? '',
      catDes: json['cat_des']?.toString() ?? 'Sin Categoría',
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class PriceListLine {
  final String coLin;
  final String linDes;
  final int count;

  PriceListLine({
    required this.coLin,
    required this.linDes,
    required this.count,
  });

  factory PriceListLine.fromJson(Map<String, dynamic> json) {
    return PriceListLine(
      coLin: json['co_lin']?.toString() ?? '',
      linDes: json['lin_des']?.toString() ?? 'Sin Línea',
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class PriceListItem {
  final String coArt;
  final String artDes;
  final String? coLin;
  final String? linDes;
  final String? coCat;
  final String? catDes;
  final String? marca;
  final String? modelo;
  final double stockDisponible;
  final double precVta1; // Crédito USD
  final double precVta2; // Contado USD
  final double precVta3;
  final double precVta4;
  final double precVta1Bs; // Crédito Bs
  final double precVta2Bs; // Contado Bs
  final double precVta3Bs;
  final double precVta4Bs;
  final double precVta1SinIva;
  final double precVta2SinIva;
  final double precVta3SinIva;
  final double precVta4SinIva;
  final double precVta1SinIvaBs;
  final double precVta2SinIvaBs;
  final double precVta3SinIvaBs;
  final double precVta4SinIvaBs;
  final double precUsd;
  final double precBs;
  final double porcImpuesto;
  final String tipoImpuestoDesc;
  final bool esPromocion;

  PriceListItem({
    required this.coArt,
    required this.artDes,
    this.coLin,
    this.linDes,
    this.coCat,
    this.catDes,
    this.marca,
    this.modelo,
    required this.stockDisponible,
    required this.precVta1,
    required this.precVta2,
    required this.precVta3,
    required this.precVta4,
    required this.precVta1Bs,
    required this.precVta2Bs,
    required this.precVta3Bs,
    required this.precVta4Bs,
    required this.precVta1SinIva,
    required this.precVta2SinIva,
    this.precVta3SinIva = 0.0,
    this.precVta4SinIva = 0.0,
    required this.precVta1SinIvaBs,
    required this.precVta2SinIvaBs,
    this.precVta3SinIvaBs = 0.0,
    this.precVta4SinIvaBs = 0.0,
    required this.precUsd,
    required this.precBs,
    required this.porcImpuesto,
    required this.tipoImpuestoDesc,
    required this.esPromocion,
  });

  factory PriceListItem.fromJson(Map<String, dynamic> json) {
    return PriceListItem(
      coArt: json['co_art']?.toString() ?? '',
      artDes: json['art_des']?.toString() ?? '',
      coLin: json['co_lin']?.toString(),
      linDes: json['lin_des']?.toString(),
      coCat: json['co_cat']?.toString(),
      catDes: json['cat_des']?.toString(),
      marca: json['marca']?.toString(),
      modelo: json['modelo']?.toString(),
      stockDisponible: (json['stock_disponible'] as num?)?.toDouble() ?? 0.0,
      precVta1: (json['prec_vta1'] as num?)?.toDouble() ?? 0.0,
      precVta2: (json['prec_vta2'] as num?)?.toDouble() ?? 0.0,
      precVta3: (json['prec_vta3'] as num?)?.toDouble() ?? 0.0,
      precVta4: (json['prec_vta4'] as num?)?.toDouble() ?? 0.0,
      precVta1Bs: (json['prec_vta1_bs'] as num?)?.toDouble() ?? 0.0,
      precVta2Bs: (json['prec_vta2_bs'] as num?)?.toDouble() ?? 0.0,
      precVta3Bs: (json['prec_vta3_bs'] as num?)?.toDouble() ?? 0.0,
      precVta4Bs: (json['prec_vta4_bs'] as num?)?.toDouble() ?? 0.0,
      precVta1SinIva: (json['prec_vta1_sin_iva'] as num?)?.toDouble() ?? 0.0,
      precVta2SinIva: (json['prec_vta2_sin_iva'] as num?)?.toDouble() ?? 0.0,
      precVta3SinIva: (json['prec_vta3_sin_iva'] as num?)?.toDouble() ?? 0.0,
      precVta4SinIva: (json['prec_vta4_sin_iva'] as num?)?.toDouble() ?? 0.0,
      precVta1SinIvaBs: (json['prec_vta1_sin_iva_bs'] as num?)?.toDouble() ?? 0.0,
      precVta2SinIvaBs: (json['prec_vta2_sin_iva_bs'] as num?)?.toDouble() ?? 0.0,
      precVta3SinIvaBs: (json['prec_vta3_sin_iva_bs'] as num?)?.toDouble() ?? 0.0,
      precVta4SinIvaBs: (json['prec_vta4_sin_iva_bs'] as num?)?.toDouble() ?? 0.0,
      precUsd: (json['prec_usd'] as num?)?.toDouble() ?? 0.0,
      precBs: (json['prec_bs'] as num?)?.toDouble() ?? 0.0,
      porcImpuesto: (json['porc_impuesto'] as num?)?.toDouble() ?? 0.0,
      tipoImpuestoDesc: json['tipo_impuesto_desc']?.toString() ?? 'G',
      esPromocion: json['es_promocion'] == true ||
          (json['can_agr'] != null && NumberUtils.toInt(json['can_agr']) == 2),
    );
  }
}

class NumberUtils {
  static int toInt(dynamic val) {
    if (val is int) return val;
    if (val is double) return val.toInt();
    if (val is String) return int.tryParse(val) ?? 0;
    return 0;
  }
}

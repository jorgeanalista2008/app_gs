import 'package:flutter_test/flutter_test.dart';
import 'package:app_gs/models/price_list_model.dart';

void main() {
  group('PriceListModel parsing tests', () {
    test('parses PriceListResponse correctly from backend JSON', () {
      final jsonMap = {
        'meta': {
          'generated_at': '2026-10-15T12:00:00Z',
          'bcv_rate': 42.50,
          'warehouse': '01',
          'warehouse_name': 'Barquisimeto',
          'price_type': 'CONTADO',
          'price_type_label': 'Precios de Contado',
          'total_items': 1,
          'in_stock_items': 1,
          'promo_items': 0,
          'company': {
            'razon_social': 'Grupo Solsumed, C.A.',
            'rif': 'J-12345678-9',
            'telefonos': '0251-1234567',
          },
        },
        'categories': [
          {
            'co_cat': 'CAT-01',
            'cat_des': 'MEDICAMENTOS',
            'count': 1,
          }
        ],
        'lines': [
          {
            'co_lin': 'LIN-01',
            'lin_des': 'ANTIBIOTICOS',
            'count': 1,
          }
        ],
        'items': [
          {
            'id': 'ART-001',
            'co_art': 'AMOXI500',
            'art_des': 'AMOXICILINA 500MG CAP',
            'co_cat': 'CAT-01',
            'cat_des': 'MEDICAMENTOS',
            'co_lin': 'LIN-01',
            'lin_des': 'ANTIBIOTICOS',
            'modelo': 'GENERICO',
            'stock_disponible': 150.0,
            'prec_vta1': 5.0,
            'prec_vta2': 4.5,
            'prec_vta3': 4.0,
            'prec_vta4': 3.8,
            'prec_vta1_bs': 212.5,
            'prec_vta2_bs': 191.25,
            'prec_vta3_bs': 170.0,
            'prec_vta4_bs': 161.5,
            'prec_usd': 4.5,
            'prec_bs': 191.25,
            'prec_vta1_sin_iva': 4.31,
            'prec_vta2_sin_iva': 3.87,
            'porc_impuesto': 16.0,
            'tipo_impuesto_desc': 'IVA 16%',
            'es_promocion': false,
          }
        ],
      };

      final response = PriceListResponse.fromJson(jsonMap);

      expect(response.meta.bcvRate, 42.50);
      expect(response.meta.warehouse, '01');
      expect(response.meta.warehouseName, 'Barquisimeto');
      expect(response.meta.priceType, 'CONTADO');
      expect(response.meta.razonSocial, 'Grupo Solsumed, C.A.');

      expect(response.categories.length, 1);
      final cat = response.categories.first;
      expect(cat.coCat, 'CAT-01');
      expect(cat.catDes, 'MEDICAMENTOS');
      expect(cat.count, 1);

      expect(response.lines.length, 1);
      final line = response.lines.first;
      expect(line.coLin, 'LIN-01');
      expect(line.linDes, 'ANTIBIOTICOS');

      expect(response.items.length, 1);
      final item = response.items.first;
      expect(item.coArt, 'AMOXI500');
      expect(item.artDes, 'AMOXICILINA 500MG CAP');
      expect(item.stockDisponible, 150.0);
      expect(item.precVta1, 5.0);
      expect(item.precVta2, 4.5);
      expect(item.precUsd, 4.5);
      expect(item.precBs, 191.25);
      expect(item.esPromocion, isFalse);
    });

    test('handles empty and null fields gracefully', () {
      final jsonMap = <String, dynamic>{
        'meta': null,
        'categories': null,
        'lines': null,
        'items': null,
      };

      final response = PriceListResponse.fromJson(jsonMap);
      expect(response.meta.bcvRate, 0.0);
      expect(response.meta.priceType, '4_PRECIOS');
      expect(response.categories, isEmpty);
      expect(response.lines, isEmpty);
      expect(response.items, isEmpty);
    });
  });
}

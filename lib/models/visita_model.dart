import 'dart:convert';

class VisitaModel {
  final String id;
  final String customerId;
  final String customerName;
  final String address;
  final String city;
  final String codeClientProfit;
  final String taxId;
  final String visitDateFrom;
  final String visitDateTo;
  final String notes;
  final int priority;
  final String status;
  final String? completedAt;
  final bool sincronizado;
  final String? packId;
  final String? packName;
  final String? packType;
  final List<int> questionIds;
  final String? cancelReasonCode;
  final String? cancelReasonNote;
  final String? cancelPhoto1Path;
  final String? cancelPhoto2Path;
  final int? cancelPhoto1Id;
  final int? cancelPhoto2Id;
  final String? updatedAt;
  final String? startedAt;

  VisitaModel({
    required this.id,
    required this.customerId,
    this.customerName = '',
    this.address = '',
    this.city = '',
    this.codeClientProfit = '',
    this.taxId = '',
    required this.visitDateFrom,
    required this.visitDateTo,
    this.notes = '',
    this.priority = 1,
    this.status = 'PENDING',
    this.completedAt,
    this.sincronizado = false,
    this.packId,
    this.packName,
    this.packType,
    this.questionIds = const [],
    this.cancelReasonCode,
    this.cancelReasonNote,
    this.cancelPhoto1Path,
    this.cancelPhoto2Path,
    this.cancelPhoto1Id,
    this.cancelPhoto2Id,
    this.updatedAt,
    this.startedAt,
  });

  factory VisitaModel.fromJson(Map<String, dynamic> json) {
    List<int> parsedQuestionIds = [];
    final qIdsRaw = json['question_ids'];
    if (qIdsRaw is List) {
      parsedQuestionIds = qIdsRaw
          .map((e) => int.tryParse(e.toString()) ?? 0)
          .where((id) => id > 0)
          .toList();
    } else if (qIdsRaw is String && qIdsRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(qIdsRaw);
        if (decoded is List) {
          parsedQuestionIds = decoded
              .map((e) => int.tryParse(e.toString()) ?? 0)
              .where((id) => id > 0)
              .toList();
        }
      } catch (_) {}
    }

    return VisitaModel(
      id: json['id']?.toString() ?? '',
      customerId: json['customer_id']?.toString() ?? '',
      customerName: json['customer_name']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      codeClientProfit: json['code_client_profit']?.toString() ?? '',
      taxId: json['tax_id']?.toString() ?? '',
      visitDateFrom: json['visit_date_from']?.toString() ?? '',
      visitDateTo: json['visit_date_to']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      priority: json['priority'] is int 
          ? json['priority'] 
          : int.tryParse(json['priority']?.toString() ?? '1') ?? 1,
      status: json['status']?.toString() ?? 'PENDING',
      completedAt: json['completed_at']?.toString(),
      sincronizado: json['sincronizado'] == 1 || json['sincronizado'] == true,
      packId: json['pack_id']?.toString(),
      packName: json['pack_name']?.toString(),
      packType: json['pack_type']?.toString(),
      questionIds: parsedQuestionIds,
      cancelReasonCode: json['cancel_reason_code']?.toString(),
      cancelReasonNote: json['cancel_reason_note']?.toString(),
      cancelPhoto1Path: json['cancel_photo_1_path']?.toString(),
      cancelPhoto2Path: json['cancel_photo_2_path']?.toString(),
      cancelPhoto1Id: json['cancel_photo_1_id'] is int
          ? json['cancel_photo_1_id']
          : int.tryParse(json['cancel_photo_1_id']?.toString() ?? ''),
      cancelPhoto2Id: json['cancel_photo_2_id'] is int
          ? json['cancel_photo_2_id']
          : int.tryParse(json['cancel_photo_2_id']?.toString() ?? ''),
      updatedAt: json['updated_at']?.toString(),
      startedAt: json['started_at']?.toString(),
    );
  }

  bool get tieneEvidenciaCancelacion =>
      (cancelPhoto1Path != null && cancelPhoto1Path!.isNotEmpty) ||
      (cancelPhoto2Path != null && cancelPhoto2Path!.isNotEmpty);

  static const Map<String, String> motivosCancelacion = {
    'AUSENTE': 'Cliente ausente',
    'CERRADO': 'Local cerrado',
    'REAGENDAR': 'Solicitó reagendar',
    'TRANSPORTE': 'Problema de transporte',
    'SIN_TIEMPO': 'Falta de tiempo del cliente',
    'SIN_FONDOS': 'Sin fondos para compra',
    'DIRECCION': 'Dirección no localizada',
    'OTRO': 'Otro motivo',
  };

  String get cancelReasonLabel =>
      motivosCancelacion[cancelReasonCode] ?? cancelReasonCode ?? 'Sin categoría';

  /// Duración entre `started_at` (apertura de la encuesta) y `completed_at`
  /// — null si falta alguno de los dos (visitas previas a esta migración no
  /// tienen `started_at`).
  String? get duracionTexto {
    if (startedAt == null || completedAt == null) return null;
    final inicio = DateTime.tryParse(startedAt!);
    final fin = DateTime.tryParse(completedAt!);
    if (inicio == null || fin == null) return null;
    final d = fin.difference(inicio);
    if (d.isNegative) return null;
    return '${d.inHours}h ${d.inMinutes % 60}m';
  }

  bool get isPendiente => status == 'PENDING';
  bool get isCompletada => status == 'COMPLETED';
  bool get isCancelada => status == 'CANCELLED';

  String get prioridadTexto {
    switch (priority) {
      case 1: return 'Muy Urgente';
      case 2: return 'Urgente';
      case 3: return 'Normal';
      case 4: return 'Baja';
      case 5: return 'Muy Baja';
      default: return 'Normal';
    }
  }

  String get fechaRango {
    try {
      final desde = DateTime.parse(visitDateFrom);
      final hasta = DateTime.parse(visitDateTo);
      return '${desde.day}/${desde.month} - ${hasta.day}/${hasta.month}/${hasta.year}';
    } catch (e) {
      return '$visitDateFrom - $visitDateTo';
    }
  }

  String get fechaCompletada {
    if (completedAt == null || completedAt!.isEmpty) return fechaRango;
    try {
      final dt = DateTime.parse(completedAt!);
      final hora = dt.hour.toString().padLeft(2, '0');
      final min = dt.minute.toString().padLeft(2, '0');
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} $hora:$min';
    } catch (_) {
      return completedAt!;
    }
  }

  String get diaNumero {
    try {
      final date = DateTime.parse(visitDateFrom);
      return date.day.toString();
    } catch (e) {
      return '?';
    }
  }

  String get mesAbreviado {
    try {
      final date = DateTime.parse(visitDateFrom);
      const meses = ['ENE', 'FEB', 'MAR', 'ABR', 'MAY', 'JUN', 'JUL', 'AGO', 'SEP', 'OCT', 'NOV', 'DIC'];
      return meses[date.month - 1];
    } catch (e) {
      return '';
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'customer_id': customerId,
    'customer_name': customerName,
    'address': address,
    'city': city,
    'code_client_profit': codeClientProfit,
    'tax_id': taxId,
    'visit_date_from': visitDateFrom,
    'visit_date_to': visitDateTo,
    'notes': notes,
    'priority': priority,
    'status': status,
    'completed_at': completedAt,
    'sincronizado': sincronizado ? 1 : 0,
    'pack_id': packId,
    'pack_name': packName,
    'pack_type': packType,
    'question_ids': jsonEncode(questionIds),
    'cancel_reason_code': cancelReasonCode,
    'cancel_reason_note': cancelReasonNote,
    'cancel_photo_1_path': cancelPhoto1Path,
    'cancel_photo_2_path': cancelPhoto2Path,
    'cancel_photo_1_id': cancelPhoto1Id,
    'cancel_photo_2_id': cancelPhoto2Id,
    'updated_at': updatedAt,
    'started_at': startedAt,
  };
}
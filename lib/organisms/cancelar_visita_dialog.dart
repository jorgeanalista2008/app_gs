import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../models/visita_model.dart';
import '../repositories/visita_repository.dart';
import '../atoms/photo_capture_widget.dart';

class CancelarVisitaDialog extends StatefulWidget {
  final VisitaModel visita;

  const CancelarVisitaDialog({super.key, required this.visita});

  /// Muestra el modal para cancelar la visita. Retorna `true` si fue cancelada.
  static Future<bool?> show(BuildContext context, VisitaModel visita) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CancelarVisitaDialog(visita: visita),
    );
  }

  @override
  State<CancelarVisitaDialog> createState() => _CancelarVisitaDialogState();
}

class _CancelarVisitaDialogState extends State<CancelarVisitaDialog> {
  final VisitaRepository _visitaRepo = VisitaRepository();
  final TextEditingController _motivoController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  bool _isSubmitting = false;
  String? _errorFotos;

  String? _codigoSeleccionado;
  String? _foto1Path;
  String? _foto2Path;

  @override
  void dispose() {
    _motivoController.dispose();
    super.dispose();
  }

  void _seleccionarCategoria(String codigo) {
    setState(() {
      _codigoSeleccionado = _codigoSeleccionado == codigo ? null : codigo;
    });
  }

  Future<void> _confirmarCancelacion() async {
    final formOk = _formKey.currentState!.validate();
    final tieneFoto = (_foto1Path != null && _foto1Path!.isNotEmpty) ||
        (_foto2Path != null && _foto2Path!.isNotEmpty);

    setState(() {
      _errorFotos = tieneFoto ? null : 'Debes adjuntar al menos una foto como evidencia';
    });

    if (_codigoSeleccionado == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona una categoría del motivo'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (!formOk || !tieneFoto) return;

    final motivoNota = _motivoController.text.trim();
    setState(() => _isSubmitting = true);

    try {
      final success = await _visitaRepo.cancelarVisita(
        widget.visita.id,
        motivoCodigo: _codigoSeleccionado!,
        motivoNota: motivoNota,
        foto1Path: _foto1Path,
        foto2Path: _foto2Path,
      );

      if (!mounted) return;

      if (success) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                Icon(Icons.check_circle_outline, color: Colors.white),
                SizedBox(width: 10),
                Expanded(child: Text('Visita cancelada correctamente')),
              ],
            ),
            backgroundColor: Colors.redAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo cancelar la visita. Intente nuevamente.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al cancelar visita: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Barra de arrastre superior
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Encabezado
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red[50],
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.event_busy_rounded,
                      color: Colors.red[700],
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cancelar Visita Programada',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.visita.customerName,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey[700],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (widget.visita.visitDateFrom.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              'Fecha: ${widget.visita.fechaRango}',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[500],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber[50],
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber[200]!),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Colors.amber[900], size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Selecciona una categoría, explica qué pasó y adjunta al menos una foto como evidencia. Todo quedará registrado y se sincronizará con el servidor.',
                        style: TextStyle(fontSize: 12, color: Colors.amber[900]),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Categoría del motivo (selección única)
              Text(
                'Categoría del motivo *',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey[700],
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: VisitaModel.motivosCancelacion.entries.map((e) {
                  final isSelected = _codigoSeleccionado == e.key;
                  return ChoiceChip(
                    label: Text(e.value),
                    selected: isSelected,
                    onSelected: (_) => _seleccionarCategoria(e.key),
                    labelStyle: TextStyle(
                      fontSize: 11,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      color: isSelected ? Colors.red[900] : Colors.grey[800],
                    ),
                    backgroundColor: Colors.grey[100],
                    selectedColor: Colors.red[100],
                    side: BorderSide(
                      color: isSelected ? Colors.red[400]! : Colors.grey[300]!,
                    ),
                  );
                }).toList(),
              ),

              const SizedBox(height: 14),

              // Campo de texto del motivo (siempre obligatorio)
              TextFormField(
                controller: _motivoController,
                maxLines: 3,
                maxLength: 500,
                autofocus: false,
                decoration: InputDecoration(
                  labelText: 'Explica qué pasó *',
                  hintText: 'Describe con tus palabras por qué no se pudo realizar...',
                  hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.grey[300]!),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Colors.red, width: 1.5),
                  ),
                  filled: true,
                  fillColor: Colors.grey[50],
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Debes explicar por qué no se pudo realizar la visita';
                  }
                  if (val.trim().length < 4) {
                    return 'La explicación debe tener al menos 4 caracteres';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 16),

              // Evidencia fotográfica (al menos una obligatoria)
              Text(
                'Evidencia fotográfica *',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey[700],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: PhotoCaptureWidget(
                      label: 'Foto 1',
                      visitId: widget.visita.id,
                      onPhotoTaken: (file, _) {
                        setState(() {
                          _foto1Path = file?.path;
                          if (_foto1Path != null || (_foto2Path?.isNotEmpty ?? false)) {
                            _errorFotos = null;
                          }
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: PhotoCaptureWidget(
                      label: 'Foto 2 (opcional)',
                      visitId: widget.visita.id,
                      onPhotoTaken: (file, _) {
                        setState(() {
                          _foto2Path = file?.path;
                          if (_foto2Path != null || (_foto1Path?.isNotEmpty ?? false)) {
                            _errorFotos = null;
                          }
                        });
                      },
                    ),
                  ),
                ],
              ),
              if (_errorFotos != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _errorFotos!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),

              const SizedBox(height: 16),

              // Botones de acción
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: BorderSide(color: Colors.grey[300]!),
                      ),
                      child: Text(
                        'Volver',
                        style: TextStyle(
                          color: Colors.grey[700],
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isSubmitting ? null : _confirmarCancelacion,
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.cancel_outlined, size: 20),
                      label: Text(
                        _isSubmitting ? 'Cancelando...' : 'Cancelar Visita',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red[700],
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

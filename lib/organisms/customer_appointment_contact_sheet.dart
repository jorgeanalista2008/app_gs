import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_colors.dart';
import '../models/cliente_model.dart';
import '../models/visita_model.dart';
import '../repositories/cliente_repository.dart';

class CustomerAppointmentContactSheet extends StatefulWidget {
  final VisitaModel visita;
  final ClienteModel? cliente;

  const CustomerAppointmentContactSheet({
    super.key,
    required this.visita,
    this.cliente,
  });

  static Future<void> show(
    BuildContext context,
    VisitaModel visita, {
    ClienteModel? cliente,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => CustomerAppointmentContactSheet(
        visita: visita,
        cliente: cliente,
      ),
    );
  }

  @override
  State<CustomerAppointmentContactSheet> createState() =>
      _CustomerAppointmentContactSheetState();
}

class _CustomerAppointmentContactSheetState
    extends State<CustomerAppointmentContactSheet> {
  final ClienteRepository _clienteRepo = ClienteRepository();
  ClienteModel? _cliente;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _cliente = widget.cliente;
    if (_cliente != null) {
      _isLoading = false;
    } else {
      _cargarCliente();
    }
  }

  Future<void> _cargarCliente() async {
    try {
      ClienteModel? c;
      if (widget.visita.customerId.isNotEmpty) {
        c = await _clienteRepo.getClientePorIdOCodigo(widget.visita.customerId);
      }
      if (c == null && widget.visita.taxId.isNotEmpty) {
        c = await _clienteRepo.getClientePorIdOCodigo(widget.visita.taxId);
      }
      if (c == null && widget.visita.codeClientProfit.isNotEmpty) {
        c = await _clienteRepo.getClientePorIdOCodigo(widget.visita.codeClientProfit);
      }
      if (mounted) {
        setState(() {
          _cliente = c;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  String get _nombreCliente {
    if (_cliente != null && _cliente!.name.trim().isNotEmpty) {
      return _cliente!.name;
    }
    if (widget.visita.customerName.trim().isNotEmpty) {
      return widget.visita.customerName;
    }
    return 'Cliente sin nombre';
  }

  String get _rif {
    if (_cliente != null && _cliente!.taxId.trim().isNotEmpty) {
      return _cliente!.taxId;
    }
    return widget.visita.taxId.trim();
  }

  String get _codigoProfit {
    if (_cliente != null && _cliente!.codeClientProfit.trim().isNotEmpty) {
      return _cliente!.codeClientProfit;
    }
    return widget.visita.codeClientProfit.trim();
  }

  String get _telefono {
    return _cliente?.telefono.trim() ?? '';
  }

  String get _email {
    return _cliente?.email.trim() ?? '';
  }

  String get _contacto {
    return _cliente?.contactName?.trim() ?? '';
  }

  String get _direccion {
    if (_cliente != null && _cliente!.direccion.trim().isNotEmpty) {
      return _cliente!.direccion.trim();
    }
    return widget.visita.address.trim();
  }

  String get _ciudad {
    if (_cliente != null && _cliente!.city != null && _cliente!.city!.trim().isNotEmpty) {
      return _cliente!.city!.trim();
    }
    return widget.visita.city.trim();
  }

  double? get _latitud => _cliente?.lat;
  double? get _longitud => _cliente?.lng;

  String get _mapsUrl {
    if (_latitud != null && _longitud != null && (_latitud != 0 || _longitud != 0)) {
      return 'https://www.google.com/maps/search/?api=1&query=$_latitud,$_longitud';
    }
    final query = '$_direccion, $_ciudad, Venezuela'.trim();
    return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(query)}';
  }

  String _generarResumenTexto() {
    final buffer = StringBuffer();
    buffer.writeln('📅 *CITA AGENDADA - GRUPO SOLSUMED*');
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    buffer.writeln('🏢 *Cliente:* $_nombreCliente');
    if (_rif.isNotEmpty) buffer.writeln('🆔 *RIF:* $_rif');
    if (_codigoProfit.isNotEmpty) buffer.writeln('💼 *Cód. Profit:* $_codigoProfit');
    if (_contacto.isNotEmpty) buffer.writeln('👤 *Contacto:* $_contacto');
    if (_telefono.isNotEmpty) buffer.writeln('📞 *Teléfono:* $_telefono');
    if (_email.isNotEmpty) buffer.writeln('✉️ *Correo:* $_email');
    
    final dirCompleta = [if (_direccion.isNotEmpty) _direccion, if (_ciudad.isNotEmpty) _ciudad].join(', ');
    if (dirCompleta.isNotEmpty) {
      buffer.writeln('📍 *Dirección:* $dirCompleta');
    }

    if (_latitud != null && _longitud != null && (_latitud != 0 || _longitud != 0)) {
      buffer.writeln('🗺️ *Ubicación GPS:* https://maps.google.com/?q=$_latitud,$_longitud');
    } else if (dirCompleta.isNotEmpty) {
      buffer.writeln('🗺️ *Ubicación en Mapa:* $_mapsUrl');
    }

    buffer.writeln('🗓️ *Fecha Programada:* ${widget.visita.fechaRango}');
    buffer.writeln('⚡ *Prioridad:* ${widget.visita.prioridadTexto}');
    if (widget.visita.notes.trim().isNotEmpty) {
      buffer.writeln('📝 *Notas:* ${widget.visita.notes.trim()}');
    }
    buffer.writeln('━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    return buffer.toString();
  }

  Future<void> _copiarDatos() async {
    final texto = _generarResumenTexto();
    await Clipboard.setData(ClipboardData(text: texto));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.check_circle, color: Colors.white),
              SizedBox(width: 8),
              Expanded(child: Text('Datos de la cita copiados al portapapeles')),
            ],
          ),
          backgroundColor: Colors.green[700],
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _abrirEnMaps() async {
    try {
      final uri = Uri.parse(_mapsUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo abrir la aplicación de mapas: $e'),
            backgroundColor: Colors.red[700],
          ),
        );
      }
    }
  }

  Future<void> _hacerLlamada(String tel) async {
    final clean = tel.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri.parse('tel:$clean');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (_) {}
  }

  Future<void> _enviarEmail(String correo) async {
    final uri = Uri.parse('mailto:$correo?subject=Grupo%20Solsumed%20-%20Cita%20Agendada');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (_) {}
  }

  Future<void> _enviarWhatsApp({String? telefonoDirecto}) async {
    final mensaje = _generarResumenTexto();
    final encodedMsg = Uri.encodeComponent(mensaje);

    Uri uri;
    if (telefonoDirecto != null && telefonoDirecto.trim().isNotEmpty) {
      var clean = telefonoDirecto.replaceAll(RegExp(r'[^0-9+]'), '');
      if (!clean.startsWith('+') && !clean.startsWith('58') && clean.startsWith('0')) {
        clean = '58${clean.substring(1)}';
      } else if (!clean.startsWith('+') && !clean.startsWith('58')) {
        clean = '58$clean';
      }
      clean = clean.replaceAll('+', '');
      uri = Uri.parse('https://wa.me/$clean?text=$encodedMsg');
    } else {
      uri = Uri.parse('https://api.whatsapp.com/send?text=$encodedMsg');
    }

    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo abrir WhatsApp: $e'),
            backgroundColor: Colors.red[700],
          ),
        );
      }
    }
  }

  void _mostrarOpcionesWhatsApp() {
    if (_telefono.isNotEmpty) {
      showModalBottomSheet(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Enviar por WhatsApp',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.person, color: Colors.green),
                    ),
                    title: const Text('Enviar directo al cliente', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('WhatsApp a: $_telefono', style: TextStyle(color: Colors.grey[600], fontSize: 13)),
                    trailing: const Icon(Icons.send_rounded, color: Colors.green),
                    onTap: () {
                      Navigator.pop(ctx);
                      _enviarWhatsApp(telefonoDirecto: _telefono);
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.share, color: Colors.blue),
                    ),
                    title: const Text('Compartir con otro contacto / grupo', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('Abrir selector de chats de WhatsApp', style: TextStyle(color: Colors.grey[600], fontSize: 13)),
                    trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                    onTap: () {
                      Navigator.pop(ctx);
                      _enviarWhatsApp();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    } else {
      _enviarWhatsApp();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasCoords = _latitud != null && _longitud != null && (_latitud != 0 || _longitud != 0);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: AppColors.primaryColor.withValues(alpha: 0.1),
                  child: const Icon(Icons.contact_phone, color: AppColors.primaryColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Datos de Contacto de Cita',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        'Cita Agendada • ${widget.visita.fechaRango}',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.grey),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Body Content
          Flexible(
            child: _isLoading
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: CircularProgressIndicator(color: AppColors.primaryColor),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Card Cliente
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.primaryColor.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.primaryColor.withValues(alpha: 0.15),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      _nombreCliente,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: Colors.orange.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      widget.visita.prioridadTexto,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.orange[800],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  if (_rif.isNotEmpty) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.grey[200],
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'RIF: $_rif',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.grey[800]),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  if (_codigoProfit.isNotEmpty) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.blue.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'Cód: $_codigoProfit',
                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.blue),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),

                        // Datos de contacto
                        const Text(
                          'Canales de Contacto',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Contact Person
                        if (_contacto.isNotEmpty)
                          _buildInfoTile(
                            icon: Icons.person_outline,
                            label: 'Persona de Contacto',
                            value: _contacto,
                          ),

                        // Phone
                        if (_telefono.isNotEmpty)
                          _buildInfoTile(
                            icon: Icons.phone_outlined,
                            label: 'Teléfono / Móvil',
                            value: _telefono,
                            actions: [
                              IconButton(
                                icon: const Icon(Icons.call, color: Colors.green, size: 20),
                                tooltip: 'Llamar',
                                onPressed: () => _hacerLlamada(_telefono),
                              ),
                              IconButton(
                                icon: const Icon(Icons.chat, color: Colors.green, size: 20),
                                tooltip: 'Enviar WhatsApp directo',
                                onPressed: () => _enviarWhatsApp(telefonoDirecto: _telefono),
                              ),
                            ],
                          )
                        else
                          _buildInfoTile(
                            icon: Icons.phone_disabled_outlined,
                            label: 'Teléfono',
                            value: 'No registrado',
                            isMuted: true,
                          ),

                        // Email
                        if (_email.isNotEmpty)
                          _buildInfoTile(
                            icon: Icons.email_outlined,
                            label: 'Correo Electrónico',
                            value: _email,
                            actions: [
                              IconButton(
                                icon: const Icon(Icons.mail_outline, color: AppColors.primaryColor, size: 20),
                                tooltip: 'Enviar correo',
                                onPressed: () => _enviarEmail(_email),
                              ),
                            ],
                          ),

                        const SizedBox(height: 16),
                        const Text(
                          'Ubicación y Dirección',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Dirección
                        _buildInfoTile(
                          icon: Icons.location_on_outlined,
                          label: 'Dirección',
                          value: _direccion.isNotEmpty
                              ? (_ciudad.isNotEmpty ? '$_direccion, $_ciudad' : _direccion)
                              : (_ciudad.isNotEmpty ? _ciudad : 'Sin dirección especificada'),
                        ),

                        // Coordenadas GPS
                        _buildInfoTile(
                          icon: hasCoords ? Icons.my_location : Icons.map_outlined,
                          label: 'Ubicación Geográfica',
                          value: hasCoords
                              ? 'Lat: ${_latitud!.toStringAsFixed(5)}, Lng: ${_longitud!.toStringAsFixed(5)}'
                              : 'Buscar por dirección en Maps',
                          iconColor: hasCoords ? Colors.green : Colors.grey,
                          actions: [
                            TextButton.icon(
                              onPressed: _abrirEnMaps,
                              icon: const Icon(Icons.open_in_new, size: 16, color: AppColors.primaryColor),
                              label: const Text('Abrir Mapa', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.primaryColor)),
                            ),
                          ],
                        ),

                        // Notas de la cita
                        if (widget.visita.notes.trim().isNotEmpty) ...[
                          const SizedBox(height: 16),
                          const Text(
                            'Notas de la Cita',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textSecondary,
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              widget.visita.notes.trim(),
                              style: TextStyle(fontSize: 13, color: Colors.grey[800]),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),

          // Footer Action Buttons
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              child: Row(
                children: [
                  // Botón Copiar
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _copiarDatos,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: BorderSide(color: Colors.grey[300]!),
                      ),
                      icon: const Icon(Icons.copy, size: 18, color: AppColors.textPrimary),
                      label: const Text(
                        'Copiar Datos',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Botón WhatsApp
                  Expanded(
                    flex: 1,
                    child: ElevatedButton.icon(
                      onPressed: _mostrarOpcionesWhatsApp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF25D366), // Color WhatsApp
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.chat, size: 18),
                      label: const Text(
                        'WhatsApp',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoTile({
    required IconData icon,
    required String label,
    required String value,
    Color? iconColor,
    bool isMuted = false,
    List<Widget>? actions,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: iconColor ?? AppColors.primaryColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: Colors.grey[500], fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isMuted ? FontWeight.normal : FontWeight.w600,
                    color: isMuted ? Colors.grey[400] : AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          if (actions != null) ...actions,
        ],
      ),
    );
  }
}

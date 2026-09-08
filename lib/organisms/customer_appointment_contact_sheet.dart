import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_colors.dart';
import '../models/cliente_model.dart';
import '../models/visita_model.dart';
import '../repositories/cliente_repository.dart';
import '../services/database_helper.dart';
import '../repositories/survey_repository.dart';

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
    if (_cliente != null && _cliente!.telefono.trim().isNotEmpty) {
      _isLoading = false;
    } else {
      _cargarCliente();
    }
  }

  Future<void> _cargarCliente() async {
    try {
      ClienteModel? c = widget.cliente;
      final db = await DatabaseHelper.instance.database;

      // 1. Buscar en tabla `clientes` local
      if (c == null || c.telefono.trim().isEmpty) {
        if (widget.visita.customerId.isNotEmpty) {
          c = await _clienteRepo.getClientePorIdOCodigo(widget.visita.customerId);
        }
        if ((c == null || c.telefono.trim().isEmpty) && widget.visita.taxId.isNotEmpty) {
          final byTax = await _clienteRepo.getClientePorIdOCodigo(widget.visita.taxId);
          if (byTax != null) c = byTax;
        }
        if ((c == null || c.telefono.trim().isEmpty) && widget.visita.codeClientProfit.isNotEmpty) {
          final byCode = await _clienteRepo.getClientePorIdOCodigo(widget.visita.codeClientProfit);
          if (byCode != null) c = byCode;
        }
      }

      // 2. Si no tiene teléfono, buscar en `cached_customers` (datos 360)
      if (c == null || c.telefono.trim().isEmpty) {
        final cached = await db.query(
          'cached_customers',
          where: 'id = ? OR code_client_profit = ?',
          whereArgs: [widget.visita.customerId, widget.visita.codeClientProfit],
          limit: 1,
        );
        if (cached.isNotEmpty) {
          final row = cached.first;
          final phoneCached = row['phone']?.toString().trim() ?? '';
          final emailCached = row['email']?.toString().trim() ?? '';
          final addrCached = row['address']?.toString().trim() ?? '';
          final latCached = row['latitude'] is num ? (row['latitude'] as num).toDouble() : null;
          final lngCached = row['longitude'] is num ? (row['longitude'] as num).toDouble() : null;

          if (c != null) {
            c = ClienteModel(
              id: c.id,
              name: c.name,
              codeClientProfit: c.codeClientProfit,
              taxId: c.taxId,
              telefono: phoneCached.isNotEmpty ? phoneCached : c.telefono,
              email: emailCached.isNotEmpty ? emailCached : c.email,
              direccion: addrCached.isNotEmpty ? addrCached : c.direccion,
              lat: latCached ?? c.lat,
              lng: lngCached ?? c.lng,
              contactName: c.contactName,
              city: c.city,
              notes: c.notes,
            );
          } else if (phoneCached.isNotEmpty || emailCached.isNotEmpty) {
            c = ClienteModel(
              id: widget.visita.customerId,
              name: widget.visita.customerName,
              codeClientProfit: widget.visita.codeClientProfit,
              taxId: widget.visita.taxId,
              telefono: phoneCached,
              email: emailCached,
              direccion: addrCached.isNotEmpty ? addrCached : widget.visita.address,
              city: widget.visita.city,
              lat: latCached,
              lng: lngCached,
            );
          }
        }
      }

      if (mounted) {
        setState(() {
          _cliente = c;
          _isLoading = false;
        });
      }

      // 3. Si aún no tenemos teléfono y hay conexión, refrescar cliente en segundo plano
      if ((c == null || c.telefono.trim().isEmpty) && widget.visita.customerId.isNotEmpty) {
        SurveyRepository.instance.getCustomer360(customerId: widget.visita.customerId).then((c360) {
          if (c360 != null && mounted) {
            final phoneFromApi = c360.contact?.phone?.trim() ?? '';
            final emailFromApi = c360.contact?.email?.trim() ?? '';
            final addrFromApi = c360.contact?.address?.trim() ?? '';
            final contactFromApi = c360.customer['respons']?.toString().trim() ??
                c360.customer['contact_name']?.toString().trim() ??
                '';
            if (phoneFromApi.isNotEmpty || emailFromApi.isNotEmpty || contactFromApi.isNotEmpty) {
              setState(() {
                _cliente = ClienteModel(
                  id: widget.visita.customerId,
                  name: _cliente?.name ?? widget.visita.customerName,
                  codeClientProfit: widget.visita.codeClientProfit,
                  taxId: widget.visita.taxId,
                  telefono: phoneFromApi.isNotEmpty ? phoneFromApi : (_cliente?.telefono ?? ''),
                  email: emailFromApi.isNotEmpty ? emailFromApi : (_cliente?.email ?? ''),
                  contactName: contactFromApi.isNotEmpty ? contactFromApi : _cliente?.contactName,
                  direccion: addrFromApi.isNotEmpty ? addrFromApi : (_cliente?.direccion ?? widget.visita.address),
                  city: _cliente?.city ?? widget.visita.city,
                  lat: _cliente?.lat,
                  lng: _cliente?.lng,
                );
              });
              // Guardar en SQLite para que quede offline
              db.update('clientes', {
                if (phoneFromApi.isNotEmpty) 'telefono': phoneFromApi,
                if (emailFromApi.isNotEmpty) 'email': emailFromApi,
                if (contactFromApi.isNotEmpty) 'contact_name': contactFromApi,
                if (addrFromApi.isNotEmpty) 'direccion': addrFromApi,
              }, where: 'id = ? OR server_id = ?', whereArgs: [widget.visita.customerId, widget.visita.customerId]);
            }
          }
        }).catchError((_) {});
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


  Future<void> _enviarEmail(String correo) async {
    final uri = Uri.parse('mailto:$correo?subject=Grupo%20Solsumed%20-%20Cita%20Agendada');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (_) {}
  }

  Future<void> _copiarNumero(String tel) async {
    await Clipboard.setData(ClipboardData(text: tel));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(child: Text('Teléfono $tel copiado al portapapeles')),
            ],
          ),
          backgroundColor: Colors.green[700],
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _abrirWhatsAppDirecto(String tel) async {
    if (tel.trim().isEmpty) return;
    var clean = tel.replaceAll(RegExp(r'[^0-9+]'), '');
    if (!clean.startsWith('+') && !clean.startsWith('58') && clean.startsWith('0')) {
      clean = '58${clean.substring(1)}';
    } else if (!clean.startsWith('+') && !clean.startsWith('58')) {
      clean = '58$clean';
    }
    clean = clean.replaceAll('+', '');
    final uri = Uri.parse('https://wa.me/$clean');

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

  Future<void> _compartirCitaWhatsApp() async {
    final mensaje = _generarResumenTexto();
    final encodedMsg = Uri.encodeComponent(mensaje);
    final uri = Uri.parse('https://api.whatsapp.com/send?text=$encodedMsg');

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
                              if (_rif.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.grey[200],
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'RIF: $_rif',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.grey[800]),
                                  ),
                                ),
                              ],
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
                                icon: const Icon(Icons.copy_rounded, color: AppColors.textSecondary, size: 20),
                                tooltip: 'Copiar número',
                                onPressed: () => _copiarNumero(_telefono),
                              ),
                              IconButton(
                                icon: const Icon(Icons.chat, color: Color(0xFF25D366), size: 20),
                                tooltip: 'Mensaje directo por WhatsApp',
                                onPressed: () => _abrirWhatsAppDirecto(_telefono),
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

                  // Botón WhatsApp (Compartir datos de la cita)
                  Expanded(
                    flex: 1,
                    child: ElevatedButton.icon(
                      onPressed: _compartirCitaWhatsApp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF25D366), // Color WhatsApp
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.share, size: 18),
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

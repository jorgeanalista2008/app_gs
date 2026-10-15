import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_colors.dart';
import '../core/env.dart';
import '../models/cliente_model.dart';
import '../services/database_helper.dart';
import '../services/location_service.dart';
import 'customer_details_page.dart';

/// Estilos oficiales de Mapbox disponibles en la aplicación
enum MapboxStyle {
  streets(
    'streets-v12',
    'Calles',
    Icons.map_outlined,
    'Mapa urbano con avenidas y comercios detallados',
  ),
  satellite(
    'satellite-streets-v12',
    'Satélite',
    Icons.satellite_alt_outlined,
    'Fotografía satelital de alta resolución con calles',
  ),
  outdoors(
    'outdoors-v12',
    'Terreno',
    Icons.terrain_outlined,
    'Topografía, curvas de nivel y espacios abiertos',
  ),
  navigation(
    'navigation-day-v1',
    'Navegación',
    Icons.navigation_outlined,
    'Calles con contraste vial para desplazamiento',
  ),
  dark(
    'dark-v11',
    'Modo Oscuro',
    Icons.dark_mode_outlined,
    'Estilo nocturno elegante y de bajo consumo',
  );

  final String styleId;
  final String label;
  final IconData icon;
  final String description;

  const MapboxStyle(this.styleId, this.label, this.icon, this.description);
}

class MapaClientesPage extends StatefulWidget {
  const MapaClientesPage({super.key});

  @override
  State<MapaClientesPage> createState() => _MapaClientesPageState();
}

class _MapaClientesPageState extends State<MapaClientesPage> {
  final DatabaseHelper _db = DatabaseHelper.instance;
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();

  List<Map<String, dynamic>> _clientes = [];
  List<Map<String, dynamic>> _visitas = [];
  bool _isLoading = true;
  LatLng? _miPosicion;
  Map<String, dynamic>? _clienteSeleccionado;

  // Configuración de Mapbox
  MapboxStyle _estiloActual = MapboxStyle.streets;

  // Filtro de marcadores en el mapa
  String _filtroEstado = 'todos'; // 'todos', 'visitados', 'sin_visitar'
  bool _mostrarBuscador = false;
  String _queryBusqueda = '';

  @override
  void initState() {
    super.initState();
    _loadData();
    _getMyLocation();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  double? _parseDouble(dynamic v) {
    if (v == null) return null;
    if (v is double) return v;
    if (v is int) return v.toDouble();
    return double.tryParse(v.toString());
  }

  Future<void> _getMyLocation({bool moverCamara = false}) async {
    final position = await LocationService.getCurrentLocation();
    if (position != null && mounted) {
      final nuevaPos = LatLng(position.latitude, position.longitude);
      setState(() {
        _miPosicion = nuevaPos;
      });
      if (moverCamara) {
        _mapController.move(nuevaPos, 15.0);
      }
    }
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);

    try {
      final clientes = await _db.getClientesConGps();
      final visitas = await _db.getVisitas();

      if (mounted) {
        setState(() {
          _clientes = clientes;
          _visitas = visitas;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _clienteTieneVisita(String clienteId) {
    return _visitas.any((v) => v['customer_id']?.toString() == clienteId);
  }

  int _contarVisitas(String clienteId) {
    return _visitas
        .where((v) => v['customer_id']?.toString() == clienteId)
        .length;
  }

  double _distanciaKm(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * (math.pi / 180);
    final dLng = (lng2 - lng1) * (math.pi / 180);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * (math.pi / 180)) *
            math.cos(lat2 * (math.pi / 180)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return r * c;
  }

  String _formatearDistancia(double km) {
    if (km < 1) return '${(km * 1000).round()} m';
    if (km < 10) return '${km.toStringAsFixed(1)} km';
    return '${km.round()} km';
  }

  LatLng get _initialCenter {
    if (_miPosicion != null) return _miPosicion!;
    for (final c in _clientes) {
      final lat = _parseDouble(c['lat']);
      final lng = _parseDouble(c['lng']);
      if (lat != null && lng != null && (lat != 0 || lng != 0)) {
        return LatLng(lat, lng);
      }
    }
    // Centro geográfico de referencia en Venezuela
    return const LatLng(10.1620, -68.0077);
  }

  List<Map<String, dynamic>> get _clientesConGps {
    return _clientes.where((c) {
      final lat = _parseDouble(c['lat']);
      final lng = _parseDouble(c['lng']);
      return lat != null && lng != null && (lat != 0 || lng != 0);
    }).toList();
  }

  List<Map<String, dynamic>> get _clientesFiltrados {
    return _clientesConGps.where((c) {
      final clienteId = c['id']?.toString() ?? '';
      final tieneVisita = _clienteTieneVisita(clienteId);

      // Filtro de estado
      if (_filtroEstado == 'visitados' && !tieneVisita) return false;
      if (_filtroEstado == 'sin_visitar' && tieneVisita) return false;

      // Filtro de búsqueda
      if (_queryBusqueda.isNotEmpty) {
        final query = _queryBusqueda.toLowerCase();
        final name = (c['name'] ?? '').toString().toLowerCase();
        final rif = (c['tax_id'] ?? '').toString().toLowerCase();
        final code = (c['code_client_profit'] ?? '').toString().toLowerCase();
        if (!name.contains(query) &&
            !rif.contains(query) &&
            !code.contains(query)) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  void _encuadrarClientes() {
    final puntos = <LatLng>[];
    for (final c in _clientesFiltrados) {
      final lat = _parseDouble(c['lat']);
      final lng = _parseDouble(c['lng']);
      if (lat != null && lng != null) {
        puntos.add(LatLng(lat, lng));
      }
    }
    if (_miPosicion != null) puntos.add(_miPosicion!);

    if (puntos.isNotEmpty) {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(puntos),
          padding: const EdgeInsets.all(50),
        ),
      );
    }
  }

  Future<void> _abrirEnNavegador(double lat, double lng, String nombre) async {
    final googleMapsUrl = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving',
    );
    try {
      if (await canLaunchUrl(googleMapsUrl)) {
        await launchUrl(googleMapsUrl, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(googleMapsUrl, mode: LaunchMode.platformDefault);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo abrir el navegador de mapas: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _verFichaCliente(Map<String, dynamic> cliente) {
    final model = ClienteModel.fromJson(cliente);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CustomerDetailsPage(cliente: model)),
    );
  }

  Future<void> _actualizarCoordenadas(Map<String, dynamic> cliente) async {
    if (_miPosicion == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo obtener tu ubicación actual. Enciende el GPS.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final db = await _db.database;
    await db.update(
      'clientes',
      {
        'lat': _miPosicion!.latitude,
        'lng': _miPosicion!.longitude,
        'coordenadas_actualizadas': 1,
      },
      where: 'id = ?',
      whereArgs: [cliente['id']],
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('📍 Coordenadas de ${cliente['name']} actualizadas'),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
      ),
    );

    _loadData();
    setState(() => _clienteSeleccionado = null);
  }

  void _mostrarSelectorEstilos() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primaryColor.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.layers,
                          color: AppColors.primaryColor,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Capas de Mapa (Mapbox)',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Elige el tipo de visualización que prefieras',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const Divider(height: 1),
                ...MapboxStyle.values.map((estilo) {
                  final isSelected = _estiloActual == estilo;
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 2,
                    ),
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primaryColor.withValues(alpha: 0.1)
                            : Colors.grey[100],
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        estilo.icon,
                        color: isSelected
                            ? AppColors.primaryColor
                            : Colors.grey[700],
                        size: 22,
                      ),
                    ),
                    title: Text(
                      estilo.label,
                      style: TextStyle(
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.w600,
                        fontSize: 14,
                        color: isSelected
                            ? AppColors.primaryColor
                            : AppColors.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      estilo.description,
                      style: TextStyle(fontSize: 11.5, color: Colors.grey[600]),
                    ),
                    trailing: isSelected
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryColor,
                          )
                        : null,
                    onTap: () {
                      setState(() => _estiloActual = estilo);
                      Navigator.pop(ctx);
                    },
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  },
);
}

  List<Marker> _buildMarkers() {
    final markers = <Marker>[];

    // Marcador de Mi Posición GPS
    if (_miPosicion != null) {
      markers.add(
        Marker(
          point: _miPosicion!,
          width: 50,
          height: 50,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.blue.withValues(alpha: 0.25),
                ),
              ),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.blue[700],
                  border: Border.all(color: Colors.white, width: 3),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Marcadores de clientes
    for (var cliente in _clientesFiltrados) {
      final lat = _parseDouble(cliente['lat']);
      final lng = _parseDouble(cliente['lng']);
      if (lat != null && lng != null) {
        final clienteId = cliente['id']?.toString() ?? '';
        final tieneVisita = _clienteTieneVisita(clienteId);
        final visitasCount = _contarVisitas(clienteId);
        final esSeleccionado = _clienteSeleccionado?['id'] == cliente['id'];

        markers.add(
          Marker(
            point: LatLng(lat, lng),
            width: esSeleccionado ? 100 : 85,
            height: esSeleccionado ? 90 : 75,
            child: GestureDetector(
              onTap: () {
                setState(() => _clienteSeleccionado = cliente);
                _mapController.move(LatLng(lat, lng), 16.0);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Etiqueta flotante con nombre
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: esSeleccionado
                          ? AppColors.primaryColor
                          : Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: esSeleccionado
                            ? Colors.white
                            : Colors.grey.withValues(alpha: 0.3),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    child: Text(
                      cliente['name']?.toString() ?? '',
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.bold,
                        color: esSeleccionado
                            ? Colors.white
                            : AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 2),

                  // Pin sólido de alta visibilidad con halo blanco y badge
                  Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      // Base del pin
                      Positioned(
                        bottom: 0,
                        child: Container(
                          width: 10,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                      // Halo blanco para máximo contraste sobre cualquier fondo/terreno
                      Icon(
                        Icons.location_on,
                        color: Colors.white,
                        size: esSeleccionado ? 38 : 32,
                      ),
                      // Pin sólido (Verde = Visitado, Rojo = Sin Visitar)
                      Icon(
                        Icons.location_on,
                        color: tieneVisita
                            ? const Color(0xFF2E7D32)
                            : const Color(0xFFD32F2F),
                        size: esSeleccionado ? 34 : 28,
                      ),
                      // Punto central blanco estilo nativo
                      Positioned(
                        top: esSeleccionado ? 8 : 6.5,
                        child: Container(
                          width: esSeleccionado ? 7 : 5.5,
                          height: esSeleccionado ? 7 : 5.5,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      // Contador de visitas (solo en visitados)
                      if (tieneVisita && visitasCount > 0)
                        Positioned(
                          right: -4,
                          top: -3,
                          child: Container(
                            padding: const EdgeInsets.all(3.5),
                            decoration: BoxDecoration(
                              color: AppColors.primaryColor,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.2),
                                  blurRadius: 3,
                                ),
                              ],
                            ),
                            child: Text(
                              '$visitasCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 8.5,
                                fontWeight: FontWeight.bold,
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

    return markers;
  }

  @override
  Widget build(BuildContext context) {
    final visitadosCount = _clientesConGps
        .where((c) => _clienteTieneVisita(c['id']?.toString() ?? ''))
        .length;
    final sinVisitarCount = _clientesConGps.length - visitadosCount;

    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        titleSpacing: 0,
        title: _mostrarBuscador
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                decoration: const InputDecoration(
                  hintText: 'Buscar en el mapa...',
                  hintStyle: TextStyle(color: Colors.white70),
                  border: InputBorder.none,
                ),
                onChanged: (q) => setState(() => _queryBusqueda = q.trim()),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Mapa de Clientes',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    '${_clientesConGps.length} con GPS • Mapbox ${_estiloActual.label}',
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              ),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        elevation: 1,
        actions: [
          IconButton(
            icon: Icon(_mostrarBuscador ? Icons.close : Icons.search),
            tooltip: _mostrarBuscador ? 'Cerrar búsqueda' : 'Buscar cliente',
            onPressed: () {
              setState(() {
                _mostrarBuscador = !_mostrarBuscador;
                if (!_mostrarBuscador) {
                  _searchController.clear();
                  _queryBusqueda = '';
                }
              });
            },
          ),
          IconButton(
            icon: const Icon(Icons.layers_outlined),
            tooltip: 'Cambiar capa Mapbox',
            onPressed: _mostrarSelectorEstilos,
          ),
          IconButton(
            icon: const Icon(Icons.center_focus_strong),
            tooltip: 'Ver todos los clientes',
            onPressed: _encuadrarClientes,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.primaryColor),
            )
          : Stack(
              children: [
                // Mapa interactivo con Mapbox Tiles API
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _initialCenter,
                    initialZoom: 13.0,
                    minZoom: 4.0,
                    maxZoom: 20.0,
                    onTap: (tapPosition, point) {
                      if (_clienteSeleccionado != null) {
                        setState(() => _clienteSeleccionado = null);
                      }
                    },
                  ),
                  children: [
                    TileLayer(
                      key: ValueKey(_estiloActual.styleId),
                      urlTemplate:
                          'https://api.mapbox.com/styles/v1/mapbox/${_estiloActual.styleId}/tiles/256/{z}/{x}/{y}@2x?access_token=${Env.mapboxAccessToken}',
                      userAgentPackageName: 'com.solsumed.app',
                      maxZoom: 20,
                      minZoom: 4,
                    ),
                    MarkerLayer(markers: _buildMarkers()),
                    RichAttributionWidget(
                      attributions: [
                        TextSourceAttribution(
                          'Mapbox',
                          onTap: () => launchUrl(
                            Uri.parse('https://www.mapbox.com/about/maps/'),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                        TextSourceAttribution(
                          'OpenStreetMap',
                          onTap: () => launchUrl(
                            Uri.parse(
                              'https://www.openstreetmap.org/copyright',
                            ),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

                // Filtros flotantes superiores (Todos, Visitados, Sin visitar)
                Positioned(
                  top: 10,
                  left: 12,
                  right: 12,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildFilterPill(
                          label: 'Todos (${_clientesConGps.length})',
                          selected: _filtroEstado == 'todos',
                          onTap: () => setState(() => _filtroEstado = 'todos'),
                        ),
                        const SizedBox(width: 8),
                        _buildFilterPill(
                          label: 'Visitados ($visitadosCount)',
                          icon: Icons.check_circle,
                          iconColor: Colors.green[700],
                          selected: _filtroEstado == 'visitados',
                          onTap: () =>
                              setState(() => _filtroEstado = 'visitados'),
                        ),
                        const SizedBox(width: 8),
                        _buildFilterPill(
                          label: 'Sin visitar ($sinVisitarCount)',
                          icon: Icons.cancel,
                          iconColor: Colors.red[700],
                          selected: _filtroEstado == 'sin_visitar',
                          onTap: () =>
                              setState(() => _filtroEstado = 'sin_visitar'),
                        ),
                      ],
                    ),
                  ),
                ),

                // Botones flotantes laterales de control
                Positioned(
                  right: 12,
                  bottom: _clienteSeleccionado != null ? 220 : 24,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Botón Mi Ubicación
                      FloatingActionButton.small(
                        heroTag: 'fab_my_location',
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.primaryColor,
                        tooltip: 'Mi ubicación GPS',
                        onPressed: () => _getMyLocation(moverCamara: true),
                        child: const Icon(Icons.my_location, size: 20),
                      ),
                      const SizedBox(height: 8),

                      // Botón Zoom In
                      FloatingActionButton.small(
                        heroTag: 'fab_zoom_in',
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.grey[800],
                        tooltip: 'Acercar',
                        onPressed: () {
                          final currentZoom = _mapController.camera.zoom;
                          _mapController.move(
                            _mapController.camera.center,
                            (currentZoom + 1).clamp(4.0, 20.0),
                          );
                        },
                        child: const Icon(Icons.add, size: 20),
                      ),
                      const SizedBox(height: 6),

                      // Botón Zoom Out
                      FloatingActionButton.small(
                        heroTag: 'fab_zoom_out',
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.grey[800],
                        tooltip: 'Alejar',
                        onPressed: () {
                          final currentZoom = _mapController.camera.zoom;
                          _mapController.move(
                            _mapController.camera.center,
                            (currentZoom - 1).clamp(4.0, 20.0),
                          );
                        },
                        child: const Icon(Icons.remove, size: 20),
                      ),
                    ],
                  ),
                ),

                // Panel inferior: cliente seleccionado
                if (_clienteSeleccionado != null)
                  Positioned(
                    bottom: 16,
                    left: 12,
                    right: 12,
                    child: _buildClientePanel(_clienteSeleccionado!),
                  ),
              ],
            ),
    );
  }

  Widget _buildFilterPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
    Color? iconColor,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? AppColors.primaryColor : Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.15),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 14,
                  color: selected
                      ? Colors.white
                      : (iconColor ?? Colors.grey[700]),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: selected ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildClientePanel(Map<String, dynamic> cliente) {
    final clienteId = cliente['id']?.toString() ?? '';
    final tieneVisita = _clienteTieneVisita(clienteId);
    final visitasCount = _contarVisitas(clienteId);
    final lat = _parseDouble(cliente['lat']);
    final lng = _parseDouble(cliente['lng']);
    final tieneCoordenadas = lat != null && lng != null;

    String? distanciaTexto;
    if (_miPosicion != null && tieneCoordenadas) {
      final d = _distanciaKm(
        _miPosicion!.latitude,
        _miPosicion!.longitude,
        lat,
        lng,
      );
      distanciaTexto = _formatearDistancia(d);
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cabecera: Nombre y botón cerrar
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cliente['name']?.toString() ?? 'Cliente',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                        height: 1.2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if ((cliente['code_client_profit'] ?? '').isNotEmpty)
                          Text(
                            'Cód: ${cliente['code_client_profit']}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey[700],
                            ),
                          ),
                        if ((cliente['tax_id'] ?? '').isNotEmpty)
                          Text(
                            'RIF: ${cliente['tax_id']}',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                        if (distanciaTexto != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primaryColor.withValues(
                                alpha: 0.1,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.near_me,
                                  size: 11,
                                  color: AppColors.primaryColor,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  'A $distanciaTexto de ti',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.primaryColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => setState(() => _clienteSeleccionado = null),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Estado de visitas
          Row(
            children: [
              Icon(
                tieneVisita ? Icons.check_circle : Icons.cancel,
                size: 14,
                color: tieneVisita ? Colors.green[700] : Colors.red[700],
              ),
              const SizedBox(width: 6),
              Text(
                tieneVisita
                    ? '$visitasCount visita(s) registrada(s)'
                    : 'Sin visitas registradas',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tieneVisita ? Colors.green[700] : Colors.red[700],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Botones de acción principales
          Row(
            children: [
              // Botón Cómo Llegar / Navegar con GPS
              if (tieneCoordenadas)
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _abrirEnNavegador(
                      lat,
                      lng,
                      cliente['name']?.toString() ?? '',
                    ),
                    icon: const Icon(Icons.directions, size: 16),
                    label: const Text('Cómo llegar'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green[700],
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              if (tieneCoordenadas) const SizedBox(width: 8),

              // Botón Ver Ficha
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _verFichaCliente(cliente),
                  icon: const Icon(Icons.person, size: 16),
                  label: const Text('Ver Ficha'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryColor,
                    side: const BorderSide(color: AppColors.primaryColor),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Botón secundario: Actualizar coordenadas GPS
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: () => _actualizarCoordenadas(cliente),
              icon: const Icon(Icons.my_location, size: 15),
              label: const Text('Calibrar coordenadas con mi posición actual'),
              style: TextButton.styleFrom(
                foregroundColor: Colors.grey[700],
                padding: const EdgeInsets.symmetric(vertical: 6),
                textStyle: const TextStyle(fontSize: 11.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

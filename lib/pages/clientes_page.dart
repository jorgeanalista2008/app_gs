import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../models/cliente_model.dart';
import '../repositories/cliente_repository.dart';
import '../services/auth_service.dart';
import '../services/location_service.dart';
import '../atoms/app_button.dart';
import '../atoms/app_text_field.dart';
import 'nuevo_prospecto_page.dart';
import '../services/connectivity_service.dart';
import '../atoms/sync_status_chip.dart';
import '../organisms/connection_wrapper.dart';
import 'customer_details_page.dart';
import 'mapa_clientes_page.dart';

enum FiltroGps { todos, soloConGps, sinGps }

class ClientesPage extends StatefulWidget {
  const ClientesPage({super.key});

  @override
  State<ClientesPage> createState() => _ClientesPageState();
}

class _ClientesPageState extends State<ClientesPage>
    with SingleTickerProviderStateMixin {
  final ClienteRepository _clienteRepo = ClienteRepository();
  final AuthService _authService = AuthService.instance;
  final TextEditingController _searchController = TextEditingController();
  late final TabController _tabController;

  List<ClienteModel> _clientes = [];
  List<ClienteModel> _prospectos = [];
  List<ClienteModel> _clientesFiltrados = [];
  bool _isLoading = true;
  String? _error;

  // Paginación incremental para alto rendimiento (evita lag con +1,000 clientes)
  static const int _tamanoPagina = 25;
  int _paginaActual = 1;
  List<ClienteModel> _clientesPaginados = [];
  final ScrollController _scrollController = ScrollController();

  // Filtro inteligente: Cercanía y estado GPS
  FiltroGps _filtroGps = FiltroGps.todos;
  double? _maxRadioKm;
  bool _cercaDeMiActivo = false;
  double? _miLat;
  double? _miLng;
  bool _obteniendoGps = false;
  final Map<String, double> _distanciasKm = {};

  bool _clienteTieneGps(ClienteModel c) {
    return c.lat != null &&
        c.lng != null &&
        (c.lat != 0 || c.lng != 0) &&
        !c.lat!.isNaN &&
        !c.lng!.isNaN;
  }

  int get _conGpsCount {
    final base = _tabController.index == 0 ? _clientes : _prospectos;
    return base.where(_clienteTieneGps).length;
  }

  int get _sinGpsCount {
    final base = _tabController.index == 0 ? _clientes : _prospectos;
    return base.where((c) => !_clienteTieneGps(c)).length;
  }

  bool get _hayFiltrosActivos {
    return _searchController.text.trim().length >= 2 ||
        _cercaDeMiActivo ||
        _filtroGps != FiltroGps.todos;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) _aplicarFiltro();
    });
    _loadClientes();
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 250) {
      _cargarMas();
    }
  }

  Future<void> _loadClientes() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      // 1. Pintar de inmediato lo que ya hay en SQLite — sin esto, offline
      // la pantalla esperaba primero el chequeo de conectividad de
      // `_sincronizarDesdeApi` (hasta ~5s: 3 reintentos + sonda HTTP con
      // timeout de 4s) antes de mostrar datos que ya estaban disponibles
      // localmente y no necesitaban red para nada.
      final clientesLocales = await _clienteRepo.getClientesLocales();
      if (mounted) {
        setState(() {
          _clientes = clientesLocales.where((c) => !c.isProspect).toList();
          _prospectos = clientesLocales.where((c) => c.isProspect).toList();
          _isLoading = false;
        });
        _aplicarFiltro();
      }

    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Error al cargar clientes: $e';
          _isLoading = false;
        });
      }
      return;
    }

    // 2. Sincronizar con la API si hay conexión, y refrescar la lista
    // cuando termine — ya no bloquea el primer render. Un fallo acá no debe
    // tapar la lista local ya pintada en el paso 1 con una pantalla de error.
    try {
      await _sincronizarDesdeApi();
      final clientesActualizados = await _clienteRepo.getClientesLocales();
      if (mounted) {
        setState(() {
          _clientes = clientesActualizados.where((c) => !c.isProspect).toList();
          _prospectos = clientesActualizados.where((c) => c.isProspect).toList();
        });
        _aplicarFiltro();
      }
    } catch (e) {
      print('⚠️ [ClientesPage] error refrescando desde API: $e');
    }
  }

  /// Descarga clientes y prospectos oficializados del backend antes de leer
  /// SQLite, para que la lista se mantenga al día. Se ignora si no hay
  /// conexión o si no tenemos credenciales (usuario sin username/password
  /// locales, ej. login online sin fallback).
  Future<void> _sincronizarDesdeApi() async {
    final conectado = await ConnectivityService.instance.isConnected();
    if (!conectado) return;

    final user = _authService.currentUser;
    final email = user?['username']?.toString();
    final password = user?['password']?.toString();
    if (email == null ||
        email.isEmpty ||
        password == null ||
        password.isEmpty) {
      return;
    }

    try {
      await _clienteRepo.sincronizarClientes(email: email, password: password);
      await _clienteRepo.sincronizarProspectos(
        email: email,
        password: password,
      );
    } catch (e) {
      print('⚠️ [ClientesPage] error sincronizando desde API: $e');
    }
  }

  /// Normaliza texto para búsqueda: minúsculas, sin acentos, sin espacios
  /// extras. Aplica al query y a cada campo del cliente.
  String _norm(String? s) {
    if (s == null) return '';
    var t = s.toLowerCase().trim();
    const from = 'áéíóúñü';
    const to = 'aeiounu';
    for (int i = 0; i < from.length; i++) {
      t = t.replaceAll(from[i], to[i]);
    }
    return t;
  }

  /// Normaliza RIF/cédula: quita guiones, puntos, espacios y prefijo (J/V/E/G).
  /// Permite buscar "J40199" y matchear "J-40199731-7", "J401997317", etc.
  String _normRif(String? s) {
    if (s == null) return '';
    return s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  void _aplicarFiltro() {
    final base = _tabController.index == 0 ? _clientes : _prospectos;
    final rawQuery = _searchController.text.trim();
    final query = _norm(rawQuery);
    final queryRif = _normRif(rawQuery);
    List<ClienteModel> lista;

    // 1. Iniciar búsqueda a partir de 2 letras
    if (query.length < 2) {
      lista = List.of(base);
    } else {
      lista = base.where((c) {
        // Match RIF/código sin importar guiones o prefijo (a partir de 2 caracteres)
        if (queryRif.length >= 2) {
          if (_normRif(c.taxId).contains(queryRif)) return true;
          if (_normRif(c.codeClientProfit).contains(queryRif)) return true;
        }

        // Match texto libre en TODOS los campos relevantes del modelo
        if (_norm(c.name).contains(query)) return true;
        if (_norm(c.codeClientProfit).contains(query)) return true;
        if (_norm(c.taxId).contains(query)) return true;
        if (_norm(c.telefono).contains(query)) return true;
        if (_norm(c.email).contains(query)) return true;
        if (_norm(c.direccion).contains(query)) return true;
        if (_norm(c.notes).contains(query)) return true;
        if (_norm(c.contactName).contains(query)) return true;
        if (_norm(c.city).contains(query)) return true;
        if (_norm(c.zoneCode).contains(query)) return true;
        if (_norm(c.tipo).contains(query)) return true;

        return false;
      }).toList();
    }

    // 2. Filtro de presencia de GPS
    if (_filtroGps == FiltroGps.soloConGps) {
      lista = lista.where(_clienteTieneGps).toList();
    } else if (_filtroGps == FiltroGps.sinGps) {
      lista = lista.where((c) => !_clienteTieneGps(c)).toList();
    }

    // 3. Filtro y orden por cercanía GPS
    if (_cercaDeMiActivo && _miLat != null && _miLng != null) {
      _distanciasKm.clear();
      for (final c in lista) {
        if (_clienteTieneGps(c)) {
          _distanciasKm[c.id] = _distanciaKm(_miLat!, _miLng!, c.lat!, c.lng!);
        }
      }

      // Si hay radio máximo, filtrar solo los que estén dentro del radio
      if (_maxRadioKm != null) {
        lista = lista.where((c) {
          final dist = _distanciasKm[c.id];
          return dist != null && dist <= _maxRadioKm!;
        }).toList();
      }

      // Ordenar por distancia (menores distancias primero)
      lista.sort((a, b) {
        final da = _distanciasKm[a.id] ?? double.infinity;
        final db = _distanciasKm[b.id] ?? double.infinity;
        return da.compareTo(db);
      });
    }

    setState(() {
      _clientesFiltrados = lista;
      _paginaActual = 1;
      _actualizarPaginacion();
    });

    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
  }

  void _actualizarPaginacion() {
    final fin = math.min(
      _paginaActual * _tamanoPagina,
      _clientesFiltrados.length,
    );
    _clientesPaginados = _clientesFiltrados.sublist(0, fin);
  }

  void _cargarMas() {
    if (_clientesPaginados.length < _clientesFiltrados.length) {
      setState(() {
        _paginaActual++;
        _actualizarPaginacion();
      });
    }
  }

  /// Haversine — distancia en km entre 2 coords GPS.
  double _distanciaKm(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0; // radio Tierra km
    final dLat = _deg2rad(lat2 - lat1);
    final dLng = _deg2rad(lng2 - lng1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_deg2rad(lat1)) *
            math.cos(_deg2rad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return r * c;
  }

  double _deg2rad(double deg) => deg * (math.pi / 180);

  String _formatearDistancia(double km) {
    if (km < 1) return '${(km * 1000).round()} m';
    if (km < 10) return '${km.toStringAsFixed(1)} km';
    return '${km.round()} km';
  }

  Future<void> _activarCercania(double? radioKm) async {
    if (_miLat == null || _miLng == null) {
      setState(() => _obteniendoGps = true);
      try {
        final pos = await LocationService.getCurrentLocation();
        if (pos == null) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No se pudo obtener tu ubicación GPS. Revisa permisos o enciende el GPS.',
              ),
              backgroundColor: Colors.red,
            ),
          );
          return;
        }
        if (!mounted) return;
        _miLat = pos.latitude;
        _miLng = pos.longitude;
      } finally {
        if (mounted) setState(() => _obteniendoGps = false);
      }
    }

    setState(() {
      _cercaDeMiActivo = true;
      _maxRadioKm = radioKm;
    });
    _aplicarFiltro();
  }

  void _desactivarCercania() {
    setState(() {
      _cercaDeMiActivo = false;
      _maxRadioKm = null;
      _distanciasKm.clear();
    });
    _aplicarFiltro();
  }

  void _limpiarFiltros() {
    setState(() {
      _searchController.clear();
      _filtroGps = FiltroGps.todos;
      _cercaDeMiActivo = false;
      _maxRadioKm = null;
      _distanciasKm.clear();
    });
    _aplicarFiltro();
  }

  void _abrirMapa() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const MapaClientesPage()),
    );
  }

  void _mostrarModalCercania() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 14),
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
                            color: AppColors.primaryColor.withValues(
                              alpha: 0.1,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.near_me,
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
                                'Filtro por Cercanía GPS',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Ordena o restringe según tu distancia actual',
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
                  const SizedBox(height: 6),
                  const Divider(height: 1),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    leading: const Icon(
                      Icons.sort,
                      color: AppColors.primaryColor,
                      size: 22,
                    ),
                    title: const Text(
                      'Más cercanos primero',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: const Text(
                      'Ordena todos los clientes con GPS de menor a mayor distancia',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    trailing: _cercaDeMiActivo && _maxRadioKm == null
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryColor,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _activarCercania(null);
                    },
                  ),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    leading: const Icon(
                      Icons.radar,
                      color: AppColors.primaryColor,
                      size: 22,
                    ),
                    title: const Text(
                      'A menos de 2 km',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: const Text(
                      'Clientes en tu entorno inmediato',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    trailing: _cercaDeMiActivo && _maxRadioKm == 2.0
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryColor,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _activarCercania(2.0);
                    },
                  ),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    leading: const Icon(
                      Icons.radar,
                      color: AppColors.primaryColor,
                      size: 22,
                    ),
                    title: const Text(
                      'A menos de 5 km',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: const Text(
                      'Clientes en la misma zona o sector',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    trailing: _cercaDeMiActivo && _maxRadioKm == 5.0
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryColor,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _activarCercania(5.0);
                    },
                  ),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    leading: const Icon(
                      Icons.radar,
                      color: AppColors.primaryColor,
                      size: 22,
                    ),
                    title: const Text(
                      'A menos de 10 km',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: const Text(
                      'Clientes en la misma ciudad',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    trailing: _cercaDeMiActivo && _maxRadioKm == 10.0
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryColor,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _activarCercania(10.0);
                    },
                  ),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    leading: const Icon(
                      Icons.radar,
                      color: AppColors.primaryColor,
                      size: 22,
                    ),
                    title: const Text(
                      'A menos de 25 km',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: const Text(
                      'Área metropolitana ampliada',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    trailing: _cercaDeMiActivo && _maxRadioKm == 25.0
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryColor,
                            size: 20,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _activarCercania(25.0);
                    },
                  ),
                  if (_cercaDeMiActivo) ...[
                    const Divider(height: 1),
                    ListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 0,
                      ),
                      leading: const Icon(
                        Icons.clear,
                        color: Colors.red,
                        size: 22,
                      ),
                      title: const Text(
                        'Desactivar filtro de cercanía',
                        style: TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _desactivarCercania();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _abrirNuevoProspecto() async {
    final creado = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const NuevoProspectoPage()),
    );
    if (creado == true) {
      _tabController.animateTo(1);
      _loadClientes();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text(
          'Mis Clientes',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          indicatorWeight: 3.5,
          indicatorSize: TabBarIndicatorSize.tab,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white.withValues(alpha: 0.65),
          labelStyle: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            letterSpacing: 0.2,
          ),
          unselectedLabelStyle: const TextStyle(
            fontWeight: FontWeight.normal,
            fontSize: 14,
          ),
          tabs: [
            Tab(text: 'Clientes (${_clientes.length})'),
            Tab(text: 'Prospectos (${_prospectos.length})'),
          ],
        ),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: 'Ver clientes en el mapa',
            icon: const Icon(Icons.map, color: Colors.white, size: 21),
            onPressed: _abrirMapa,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: _cercaDeMiActivo
                ? 'Ajustar filtro de cercanía'
                : 'Filtrar por cercanía GPS',
            icon: _obteniendoGps
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                : Icon(
                    _cercaDeMiActivo ? Icons.near_me : Icons.near_me_outlined,
                    color: Colors.white,
                    size: 21,
                  ),
            onPressed: _obteniendoGps ? null : _mostrarModalCercania,
          ),
          const Padding(
            padding: EdgeInsets.only(left: 4.0, right: 8.0),
            child: Center(child: SyncStatusChip()),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _abrirNuevoProspecto,
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add),
        label: const Text('Prospecto'),
      ),
      body: ConnectionWrapper(
        child: Column(
          children: [
            // Barra de búsqueda y Filtros Rápidos
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppTextField(
                    controller: _searchController,
                    labelText: 'Buscar cliente',
                    hintText:
                        'Escribe al menos 2 letras (Nombre, RIF, Código)...',
                    icon: Icons.search,
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            tooltip: 'Limpiar búsqueda',
                            onPressed: () {
                              _searchController.clear();
                              _aplicarFiltro();
                            },
                          )
                        : null,
                    onChanged: (_) => _aplicarFiltro(),
                    onSubmitted: (_) => _aplicarFiltro(),
                  ),
                  const SizedBox(height: 10),

                  // Fila horizontal de Filtros Inteligentes
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        // Chip Cercanía GPS
                        FilterChip(
                          avatar: _obteniendoGps
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.primaryColor,
                                  ),
                                )
                              : Icon(
                                  _cercaDeMiActivo
                                      ? Icons.near_me
                                      : Icons.near_me_outlined,
                                  size: 16,
                                  color: _cercaDeMiActivo
                                      ? Colors.white
                                      : AppColors.primaryColor,
                                ),
                          label: Text(
                            _cercaDeMiActivo
                                ? (_maxRadioKm != null
                                      ? '< ${_maxRadioKm!.round()} km'
                                      : 'Cercanos')
                                : 'Cercanía GPS',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _cercaDeMiActivo
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                          ),
                          selected: _cercaDeMiActivo,
                          selectedColor: AppColors.primaryColor,
                          backgroundColor: Colors.grey[100],
                          showCheckmark: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 0,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(
                              color: _cercaDeMiActivo
                                  ? AppColors.primaryColor
                                  : Colors.grey[300]!,
                            ),
                          ),
                          onSelected: (_) => _mostrarModalCercania(),
                        ),
                        const SizedBox(width: 8),

                        // Chip Con GPS
                        FilterChip(
                          avatar: Icon(
                            Icons.location_on,
                            size: 16,
                            color: _filtroGps == FiltroGps.soloConGps
                                ? Colors.white
                                : Colors.green[700],
                          ),
                          label: Text(
                            'Con GPS ($_conGpsCount)',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _filtroGps == FiltroGps.soloConGps
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                          ),
                          selected: _filtroGps == FiltroGps.soloConGps,
                          selectedColor: Colors.green[700],
                          backgroundColor: Colors.grey[100],
                          showCheckmark: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 0,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(
                              color: _filtroGps == FiltroGps.soloConGps
                                  ? Colors.green[700]!
                                  : Colors.grey[300]!,
                            ),
                          ),
                          onSelected: (selected) {
                            setState(() {
                              _filtroGps = selected
                                  ? FiltroGps.soloConGps
                                  : FiltroGps.todos;
                            });
                            _aplicarFiltro();
                          },
                        ),
                        const SizedBox(width: 8),

                        // Chip Sin GPS
                        FilterChip(
                          avatar: Icon(
                            Icons.location_off_outlined,
                            size: 16,
                            color: _filtroGps == FiltroGps.sinGps
                                ? Colors.white
                                : Colors.orange[800],
                          ),
                          label: Text(
                            'Sin GPS ($_sinGpsCount)',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _filtroGps == FiltroGps.sinGps
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                          ),
                          selected: _filtroGps == FiltroGps.sinGps,
                          selectedColor: Colors.orange[800],
                          backgroundColor: Colors.grey[100],
                          showCheckmark: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 0,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(
                              color: _filtroGps == FiltroGps.sinGps
                                  ? Colors.orange[800]!
                                  : Colors.grey[300]!,
                            ),
                          ),
                          onSelected: (selected) {
                            setState(() {
                              _filtroGps = selected
                                  ? FiltroGps.sinGps
                                  : FiltroGps.todos;
                            });
                            _aplicarFiltro();
                          },
                        ),
                        const SizedBox(width: 8),

                        // Chip Ver Mapa
                        ActionChip(
                          avatar: const Icon(
                            Icons.map_outlined,
                            size: 16,
                            color: AppColors.primaryColor,
                          ),
                          label: const Text(
                            'Ver Mapa',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryColor,
                            ),
                          ),
                          backgroundColor: AppColors.primaryColor.withValues(
                            alpha: 0.08,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 0,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(
                              color: AppColors.primaryColor.withValues(
                                alpha: 0.3,
                              ),
                            ),
                          ),
                          onPressed: _abrirMapa,
                        ),

                        // Chip Limpiar filtros (solo si hay filtros activos)
                        if (_hayFiltrosActivos) ...[
                          const SizedBox(width: 8),
                          ActionChip(
                            avatar: Icon(
                              Icons.close,
                              size: 15,
                              color: Colors.red[700],
                            ),
                            label: Text(
                              'Limpiar',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.red[700],
                              ),
                            ),
                            backgroundColor: Colors.red.withValues(alpha: 0.08),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 0,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                              side: BorderSide(
                                color: Colors.red.withValues(alpha: 0.3),
                              ),
                            ),
                            onPressed: _limpiarFiltros,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Banner inteligente de resultados (con filtros o paginación activa)
            if (_hayFiltrosActivos || _clientesFiltrados.length > _tamanoPagina)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                color: AppColors.primaryColor.withValues(alpha: 0.05),
                child: Row(
                  children: [
                    Icon(
                      _hayFiltrosActivos
                          ? Icons.filter_alt
                          : Icons.format_list_bulleted,
                      size: 16,
                      color: AppColors.primaryColor,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Mostrando ${_clientesPaginados.length} de ${_clientesFiltrados.length} '
                        '${_tabController.index == 0 ? "clientes" : "prospectos"}'
                        '${_cercaDeMiActivo ? (_maxRadioKm != null ? " • a < ${_maxRadioKm!.round()} km" : " • por cercanía") : ""}'
                        '${_filtroGps == FiltroGps.soloConGps
                            ? " • con GPS"
                            : _filtroGps == FiltroGps.sinGps
                            ? " • sin GPS"
                            : ""}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey[700],
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_hayFiltrosActivos)
                      InkWell(
                        onTap: _limpiarFiltros,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Text(
                            'Restablecer',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryColor,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

            // Contenido principal
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primaryColor),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 60, color: Colors.grey[400]),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                _error!,
                style: TextStyle(color: Colors.grey[600]),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),
            AppButton(text: 'Reintentar', onPressed: _loadClientes),
          ],
        ),
      );
    }

    if (_clientesFiltrados.isEmpty) {
      final esProspectos = _tabController.index == 1;
      final String mensaje;
      if (_hayFiltrosActivos) {
        mensaje =
            'No se encontraron ${esProspectos ? "prospectos" : "clientes"} con los filtros aplicados.';
      } else {
        mensaje = esProspectos
            ? 'No tienes prospectos. Usa el botón + para crear uno.'
            : 'No tienes clientes. Conéctate a internet para cargarlos automáticamente.';
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _hayFiltrosActivos
                    ? Icons.search_off
                    : (esProspectos
                          ? Icons.person_add_outlined
                          : Icons.people_outline),
                size: 72,
                color: Colors.grey[300],
              ),
              const SizedBox(height: 16),
              Text(
                mensaje,
                style: TextStyle(fontSize: 15, color: Colors.grey[600]),
                textAlign: TextAlign.center,
              ),
              if (_hayFiltrosActivos) ...[
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _limpiarFiltros,
                  icon: const Icon(Icons.filter_alt_off, size: 18),
                  label: const Text('Restablecer filtros'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final hayMas = _clientesPaginados.length < _clientesFiltrados.length;
    final mostrarPie = hayMas || _clientesFiltrados.length > _tamanoPagina;

    return RefreshIndicator(
      onRefresh: _loadClientes,
      color: AppColors.primaryColor,
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        itemCount:
            _clientesPaginados.length + (mostrarPie ? 1 : 0),
        itemBuilder: (context, index) {
          if (index < _clientesPaginados.length) {
            final cliente = _clientesPaginados[index];
            return _buildClienteCard(cliente);
          }

          // Pie de lista con paginación
          if (hayMas) {
            final restantes =
                _clientesFiltrados.length - _clientesPaginados.length;
            final siguientes = math.min(_tamanoPagina, restantes);
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Column(
                  children: [
                    Text(
                      'Mostrando ${_clientesPaginados.length} de ${_clientesFiltrados.length} • $restantes restantes',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.grey[600],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _cargarMas,
                      icon: const Icon(Icons.expand_more, size: 18),
                      label: Text('Cargar siguientes $siguientes'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryColor,
                        side: const BorderSide(color: AppColors.primaryColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          } else {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  '✓ Fin de los resultados (${_clientesFiltrados.length} ${_tabController.index == 0 ? "clientes" : "prospectos"})',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey[500],
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            );
          }
        },
      ),
    );
  }

  Widget _buildClienteCard(ClienteModel cliente) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: () => _mostrarDetalleCliente(cliente),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Nombre completo sin límite de líneas — un nombre compuesto
              // largo (común en Venezuela: 2 nombres + 2 apellidos) no debe
              // truncarse, porque es el único dato que identifica al cliente.
              Text(
                cliente.name,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 8),

              // Datos secundarios: Código, RIF, Distancia y Estado
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (cliente.codeClientProfit.isNotEmpty)
                          Text(
                            'Cód: ${cliente.codeClientProfit}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey[700],
                            ),
                          ),
                        if (cliente.taxId.isNotEmpty)
                          Text(
                            'RIF: ${cliente.taxId}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.grey[600],
                            ),
                          ),
                        if (_distanciasKm.containsKey(cliente.id))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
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
                                  size: 12,
                                  color: AppColors.primaryColor,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  _formatearDistancia(
                                    _distanciasKm[cliente.id]!,
                                  ),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.primaryColor,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (_clienteTieneGps(cliente))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.location_on,
                                  size: 12,
                                  color: Colors.green[700],
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  'GPS',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.green[700],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildStatusBadge(cliente),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 20, color: Colors.grey[400]),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _mostrarDetalleCliente(ClienteModel cliente) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CustomerDetailsPage(cliente: cliente),
      ),
    );
  }

  Widget _buildStatusBadge(ClienteModel c) {
    late Color color;
    late String text;
    if (c.isProspect && !c.sincronizado) {
      color = Colors.orange;
      text = 'Sin subir';
    } else if (c.isProspect && c.sincronizado) {
      color = Colors.blue;
      text = 'Subido';
    } else if (c.activo) {
      color = Colors.green;
      text = 'Activo';
    } else {
      color = Colors.red;
      text = 'Inactivo';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

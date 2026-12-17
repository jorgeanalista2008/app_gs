import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../core/env.dart';
import '../core/app_colors.dart';
import '../molecules/stat_card.dart';
import '../services/database_helper.dart';
import '../services/auth_service.dart';
import '../services/connectivity_service.dart';
import '../repositories/cliente_repository.dart';
import '../pages/visitas_page.dart';

import 'dart:async';
import '../services/sync_service.dart';
import '../services/sync_queue_service.dart';

class DashboardContent extends StatefulWidget {
  final String userName;
  final String userRole;

  const DashboardContent({
    super.key,
    required this.userName,
    required this.userRole,
  });

  @override
  State<DashboardContent> createState() => _DashboardContentState();
}

class _DashboardContentState extends State<DashboardContent> {
  final DatabaseHelper _db = DatabaseHelper.instance;
  final AuthService _authService = AuthService.instance;

  StreamSubscription<bool>? _syncServiceSub;
  StreamSubscription<bool>? _syncQueueSub;
  StreamSubscription<int>? _pendingCountSub;

  // Estadísticas
  int _totalUsuarios = 0;
  int _totalVendedores = 0;
  int _totalEncuestas = 0;
  int _totalPreguntas = 0;
  int _totalRespuestas = 0;
  int _totalVisitas = 0;
  int _visitasPendientes = 0;
  int _visitasCompletadas = 0;
  int _totalClientes = 0;
  int _totalProspectos = 0;
  int _visitasHoy = 0;
  bool _isLoading = true;

  // Tasas BCV (solo vendedor): USD y EUR
  double? _tasaUsd;
  double? _tasaEur;
  String? _tasaFecha;

  @override
  void initState() {
    super.initState();
    _loadData();

    _syncServiceSub = SyncService.instance.syncingStream.listen((syncing) {
      if (!syncing && mounted) {
        _loadData(showSpinner: false);
      }
    });

    _syncQueueSub = SyncQueueService.instance.syncingStream.listen((syncing) {
      if (!syncing && mounted) {
        _loadData(showSpinner: false);
      }
    });

    // pendingCount cambia con cada operación encolada (p. ej. cada ping GPS
    // cada 1min) — solo refresca contadores locales, sin volver a pegarle
    // a la red (eso lo dispara únicamente el fin de un ciclo de sync real,
    // arriba). Antes llamaba _loadData completo, que re-sincronizaba
    // clientes por red en cada ubicación encolada.
    _pendingCountSub = SyncQueueService.instance.pendingCountStream.listen((_) {
      if (mounted) {
        _loadData(showSpinner: false, refreshFromNetwork: false);
      }
    });
  }

  @override
  void dispose() {
    _syncServiceSub?.cancel();
    _syncQueueSub?.cancel();
    _pendingCountSub?.cancel();
    super.dispose();
  }

  Future<void> _loadData({bool showSpinner = true, bool refreshFromNetwork = true}) async {
    if (showSpinner) setState(() => _isLoading = true);

    try {
      final db = await _db.database;

      // Cargar estadísticas según rol
      if (_authService.isAdmin) {
        await _loadAdminStats(db);
      } else {
        // Intentar sincronizar clientes con backend (no bloquea si offline).
        if (refreshFromNetwork) {
          await _sincronizarClientesSiOnline();
        }
        await _loadVendedorStats(db);
        if (refreshFromNetwork) {
          _fetchTasasBcv();
        }
      }

      if (mounted) setState(() => _isLoading = false);
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  DateTime? _lastClienteSync;

  /// Trae clientes del backend si hay conexión + credenciales locales.
  /// Silencioso: cualquier error queda en logs, no rompe el dashboard.
  ///
  /// Throttlada a 1 vez por minuto: esta función se dispara cada vez que
  /// termina un ciclo de sync (2+ streams distintos pueden emitir casi a
  /// la vez), y sin freno pega el POST /salesperson/auth/customers varias
  /// veces seguidas por el mismo evento de sync.
  Future<void> _sincronizarClientesSiOnline() async {
    final now = DateTime.now();
    if (_lastClienteSync != null && now.difference(_lastClienteSync!) < const Duration(minutes: 1)) {
      return;
    }
    try {
      final online = await ConnectivityService.instance.isConnected();
      if (!online) return;
      final user = _authService.currentUser;
      final email = user?['username']?.toString();
      final password = user?['password']?.toString();
      if (email == null || email.isEmpty || password == null || password.isEmpty) {
        return;
      }
      _lastClienteSync = now;
      await ClienteRepository().sincronizarClientes(email: email, password: password);
    } catch (e) {
      print('⚠️ Dashboard sync clientes: $e');
    }
  }

  Future<void> _loadAdminStats(dynamic db) async {
    // Usuarios
    final usuarios = await db.rawQuery('SELECT COUNT(*) as total FROM usuarios');
    _totalUsuarios = (usuarios.first['total'] as int?) ?? 0;
    final vendedores = await db.rawQuery("SELECT COUNT(*) as total FROM usuarios WHERE role = 'vendedor'");
    _totalVendedores = (vendedores.first['total'] as int?) ?? 0;

    // Encuestas
    final encuestas = await db.rawQuery('SELECT COUNT(*) as total FROM encuestas');
    _totalEncuestas = (encuestas.first['total'] as int?) ?? 0;

    // Preguntas
    final preguntas = await db.rawQuery('SELECT COUNT(*) as total FROM preguntas');
    _totalPreguntas = (preguntas.first['total'] as int?) ?? 0;

    // Respuestas realizadas
    final respuestas = await db.rawQuery('SELECT COUNT(*) as total FROM respuestas_pendientes');
    _totalRespuestas = (respuestas.first['total'] as int?) ?? 0;

    // Visitas
    final visitas = await db.rawQuery('SELECT COUNT(*) as total FROM visitas');
    _totalVisitas = (visitas.first['total'] as int?) ?? 0;
    final pendientes = await db.rawQuery("SELECT COUNT(*) as total FROM visitas WHERE status = 'PENDING'");
    _visitasPendientes = (pendientes.first['total'] as int?) ?? 0;
    final completadas = await db.rawQuery("SELECT COUNT(*) as total FROM visitas WHERE status = 'COMPLETED'");
    _visitasCompletadas = (completadas.first['total'] as int?) ?? 0;

    // Clientes
    final clientes = await db.rawQuery('SELECT COUNT(*) as total FROM clientes');
    _totalClientes = (clientes.first['total'] as int?) ?? 0;
  }

  Future<void> _loadVendedorStats(dynamic db) async {
    final clientesRows = await db.rawQuery(
      "SELECT COUNT(*) as total FROM clientes WHERE is_prospect = 0",
    );
    _totalClientes = (clientesRows.first['total'] as int?) ?? 0;

    final prospectosRows = await db.rawQuery(
      "SELECT COUNT(*) as total FROM clientes WHERE is_prospect = 1",
    );
    _totalProspectos = (prospectosRows.first['total'] as int?) ?? 0;

    final pendientes = await db.rawQuery(
      "SELECT COUNT(*) as total FROM visitas WHERE status = 'PENDING'",
    );
    _visitasPendientes = (pendientes.first['total'] as int?) ?? 0;

    final completadas = await db.rawQuery(
      "SELECT COUNT(*) as total FROM visitas WHERE status = 'COMPLETED'",
    );
    _visitasCompletadas = (completadas.first['total'] as int?) ?? 0;

    final hoy = DateTime.now().toIso8601String().substring(0, 10);
    // Cuenta por `completed_at` (cuándo se completó de verdad), no por
    // `visit_date_from` (cuándo estaba agendada) — una visita atrasada que
    // se completa hoy debe contar como actividad de hoy.
    final visitasHoyRows = await db.rawQuery(
      "SELECT COUNT(*) as total FROM visitas WHERE status = 'COMPLETED' AND substr(completed_at, 1, 10) = ?",
      [hoy],
    );
    _visitasHoy = (visitasHoyRows.first['total'] as int?) ?? 0;
  }

  /// Trae tasas oficiales BCV (USD y EUR) desde backend Solsumed.
  /// Silencioso: si falla no rompe dashboard, simplemente no muestra tarjeta.
  Future<void> _fetchTasasBcv() async {
    try {
      final results = await Future.wait([
        http.get(Uri.parse('${Env.apiBaseUrl}/currency-s/latest/USD')),
        http.get(Uri.parse('${Env.apiBaseUrl}/currency-s/latest/EUR')),
      ]);
      double? usd;
      double? eur;
      String? fecha;
      for (var i = 0; i < results.length; i++) {
        final r = results[i];
        if (r.statusCode != 200) continue;
        final body = jsonDecode(r.body);
        final data = body is Map ? body['data'] : null;
        if (data is Map) {
          final rate = data['daily_rate'];
          final val = rate is num ? rate.toDouble() : double.tryParse(rate?.toString() ?? '');
          if (i == 0) usd = val;
          if (i == 1) eur = val;
          fecha ??= data['rate_date']?.toString();
        }
      }
      if (!mounted) return;
      setState(() {
        _tasaUsd = usd;
        _tasaEur = eur;
        _tasaFecha = fecha;
      });
    } catch (_) {
      // Silencioso
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primaryColor));
    }

    if (_authService.isAdmin) {
      return _buildAdminDashboard();
    }
    return _buildVendedorDashboard();
  }

  // ═══════════════════════════════════════
  // DASHBOARD ADMIN
  // ═══════════════════════════════════════
  Widget _buildAdminDashboard() {
    return RefreshIndicator(
      onRefresh: () => _loadData(showSpinner: false),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Saludo
          Text(
            'Panel de Administración',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            'Bienvenido, ${widget.userName}',
            style: TextStyle(fontSize: 14, color: Colors.grey[500]),
          ),
          const SizedBox(height: 24),

          // Sección: Usuarios
          _buildSectionTitle(Icons.people, 'Usuarios'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Total Usuarios',
                  value: _totalUsuarios.toString(),
                  icon: Icons.group,
                  iconColor: AppColors.primaryColor,
                  onTap: () {},
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatCard(
                  title: 'Vendedores',
                  value: _totalVendedores.toString(),
                  icon: Icons.person,
                  iconColor: Colors.teal,
                  onTap: () {},
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Clientes',
                  value: _totalClientes.toString(),
                  icon: Icons.business,
                  iconColor: Colors.orange,
                  onTap: () {},
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(child: SizedBox()),
            ],
          ),
          const SizedBox(height: 24),

          // Sección: Encuestas
          _buildSectionTitle(Icons.quiz, 'Encuestas'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Plantillas',
                  value: _totalEncuestas.toString(),
                  icon: Icons.assignment,
                  iconColor: Colors.indigo,
                  onTap: () {},
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatCard(
                  title: 'Preguntas',
                  value: _totalPreguntas.toString(),
                  icon: Icons.help_outline,
                  iconColor: Colors.purple,
                  onTap: () {},
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Encuestas Realizadas',
                  value: _totalRespuestas.toString(),
                  icon: Icons.check_circle,
                  iconColor: Colors.green,
                  onTap: () {},
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(child: SizedBox()),
            ],
          ),
          const SizedBox(height: 24),

          // Sección: Visitas
          _buildSectionTitle(Icons.assignment_turned_in, 'Visitas'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Pendientes',
                  value: _visitasPendientes.toString(),
                  icon: Icons.pending,
                  iconColor: Colors.orange,
                  onTap: () {},
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StatCard(
                  title: 'Completadas',
                  value: _visitasCompletadas.toString(),
                  icon: Icons.check_circle,
                  iconColor: Colors.green,
                  onTap: () {},
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Total Visitas',
                  value: _totalVisitas.toString(),
                  icon: Icons.assignment,
                  iconColor: AppColors.primaryColor,
                  onTap: () {},
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(child: SizedBox()),
            ],
          ),
        ],
      ),
    ),
  );
  }

  // ═══════════════════════════════════════
  // DASHBOARD VENDEDOR
  // ═══════════════════════════════════════
  Widget _buildVendedorDashboard() {
    final rol = _authService.userRole ?? 'vendedor';
    final esForaneo = rol == 'vendedor_foraneo';

    return RefreshIndicator(
      color: AppColors.primaryColor,
      onRefresh: _loadData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ─── Header saludo con gradiente Solsumed ───
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    AppColors.primaryColor,
                    AppColors.secondaryColor,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryColor.withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.waving_hand_rounded, color: Colors.white, size: 20),
                      const SizedBox(width: 6),
                      Text(
                        'Hola, ${widget.userName}',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      esForaneo ? 'Vendedor Foráneo' : 'Vendedor',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Resumen de tu cartera',
                    style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.85)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // ─── Sección KPIs ───
            _buildSectionTitle(Icons.insights_rounded, 'Mi Cartera'),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.35,
              children: [
                _statCard(
                  title: 'Clientes',
                  value: _totalClientes,
                  icon: Icons.people_alt_rounded,
                  color: AppColors.primaryColor,
                ),
                _statCard(
                  title: 'Prospectos',
                  value: _totalProspectos,
                  icon: Icons.person_add_alt_1_rounded,
                  color: AppColors.secondaryColor,
                ),
                _statCard(
                  title: 'Visitas Pendientes',
                  value: _visitasPendientes,
                  icon: Icons.pending_actions_rounded,
                  color: AppColors.warningColor,
                ),
                _statCard(
                  title: 'Visitas Hechas',
                  value: _visitasCompletadas,
                  icon: Icons.check_circle_rounded,
                  color: AppColors.successColor,
                ),
              ],
            ),

            const SizedBox(height: 22),

            // ─── Actividad de hoy ───
            _buildSectionTitle(Icons.today_rounded, 'Hoy'),
            const SizedBox(height: 12),
            Material(
              color: AppColors.cardColor,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const VisitasPage(initialTabIndex: 1),
                    ),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.dividerColor),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.primaryColor.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.pin_drop_rounded,
                          color: AppColors.primaryColor,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$_visitasHoy visita${_visitasHoy == 1 ? '' : 's'} completada${_visitasHoy == 1 ? '' : 's'}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              'Registro del día actual',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: Colors.grey[400]),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: 8),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _tasaCard({
    required String titulo,
    required String moneda,
    required String simbolo,
    required double? rate,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [color, color.withValues(alpha: 0.78)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.25),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  moneda,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const Spacer(),
              const Icon(Icons.trending_up_rounded, color: Colors.white, size: 16),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            titulo,
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                simbolo,
                style: const TextStyle(
                  fontSize: 14,
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 3),
              Text(
                rate != null ? rate.toStringAsFixed(2) : '—',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 3),
              const Padding(
                padding: EdgeInsets.only(bottom: 3),
                child: Text(
                  'Bs',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (_tasaFecha != null) ...[
            const SizedBox(height: 4),
            Text(
              'Al $_tasaFecha',
              style: TextStyle(
                fontSize: 9,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statCard({
    required String title,
    required int value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.dividerColor),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value.toString(),
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(IconData icon, String title) {
    return Row(
      children: [
        Icon(icon, size: 22, color: AppColors.primaryColor),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
        ),
      ],
    );
  }
}
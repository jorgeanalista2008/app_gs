import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/app_colors.dart';
import '../models/price_list_model.dart';
import '../repositories/price_list_repository.dart';
import '../services/connectivity_service.dart';

class ListaPreciosPage extends StatefulWidget {
  const ListaPreciosPage({super.key});

  @override
  State<ListaPreciosPage> createState() => _ListaPreciosPageState();
}

class _ListaPreciosPageState extends State<ListaPreciosPage> {
  final PriceListRepository _repo = PriceListRepository.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  PriceListResponse? _response;
  bool _isLoading = true;
  bool _isExporting = false;
  String? _errorMessage;
  bool _isOffline = false;

  // Filtros principales
  String _selectedWarehouse = '01'; // 01: Barquisimeto, 03: Caracas, ALL: Consolidado
  String _selectedPriceType = 'P3_P4'; // Precios 3 y 4 (Crédito Bs y Contado Bs) por defecto
  bool _inStockOnly = true;
  bool _promoOnly = false;
  String? _selectedCategory;
  String _currencyMode = 'dual'; // 'usd', 'bs', 'dual'

  final NumberFormat _usdFmt = NumberFormat.currency(symbol: '\$', decimalDigits: 2);
  final NumberFormat _bsFmt = NumberFormat.currency(symbol: 'Bs. ', decimalDigits: 2);

  // Control de scroll y paginación progresiva (50 en 50)
  final ScrollController _scrollCtrl = ScrollController();
  static const int _pageSize = 50;
  int _displayedCount = _pageSize;
  bool _isLoadingMore = false;

  @override
  void initState() {
    super.initState();
    _loadPriceList();
    _scrollCtrl.addListener(_onScroll);
    _searchCtrl.addListener(() {
      _resetPagination();
      setState(() {});
    });
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    if (_scrollCtrl.position.pixels >= _scrollCtrl.position.maxScrollExtent - 350) {
      _loadMoreItems();
    }
  }

  void _loadMoreItems() {
    if (_isLoadingMore) return;
    final totalCount = _getFilteredItems().length;
    if (_displayedCount < totalCount) {
      setState(() => _isLoadingMore = true);
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted) {
          setState(() {
            _displayedCount = (_displayedCount + _pageSize).clamp(0, totalCount);
            _isLoadingMore = false;
          });
        }
      });
    }
  }

  void _resetPagination() {
    _displayedCount = _pageSize;
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPriceList({bool forceRefresh = false}) async {
    _resetPagination();
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final online = await ConnectivityService.instance.isConnected();
    _isOffline = !online;

    try {
      final res = await _repo.getPriceList(
        priceType: _selectedPriceType,
        warehouse: _selectedWarehouse,
        inStockOnly: _inStockOnly,
        promoOnly: _promoOnly,
        category: _selectedCategory,
        forceRefresh: forceRefresh,
      );

      if (mounted) {
        setState(() {
          _response = res;
          _isLoading = false;
          if (res == null) {
            _errorMessage = 'No se pudo cargar la lista de precios. Verifica tu conexión.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Error al consultar lista de precios: $e';
        });
      }
    }
  }

  Future<void> _handleShareExcel() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              ),
              SizedBox(width: 12),
              Text('Generando archivo Excel corporativo...'),
            ],
          ),
          duration: Duration(seconds: 4),
        ),
      );

      await _repo.downloadAndShareExcel(
        priceType: _selectedPriceType,
        warehouse: _selectedWarehouse,
        inStockOnly: _inStockOnly,
        promoOnly: _promoOnly,
        category: _selectedCategory,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al compartir Excel: $e'),
            backgroundColor: AppColors.errorColor,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  List<PriceListItem> _getFilteredItems() {
    if (_response == null) return [];
    var list = _response!.items;

    final query = _searchCtrl.text.trim().toLowerCase();
    if (query.isNotEmpty) {
      list = list.where((item) {
        final matchesDesc = item.artDes.toLowerCase().contains(query);
        final matchesCode = item.coArt.toLowerCase().contains(query);
        final matchesCat = item.catDes?.toLowerCase().contains(query) ?? false;
        final matchesMarca = item.marca?.toLowerCase().contains(query) ?? false;
        final matchesModelo = item.modelo?.toLowerCase().contains(query) ?? false;
        return matchesDesc || matchesCode || matchesCat || matchesMarca || matchesModelo;
      }).toList();
    }

    if (_promoOnly) {
      list = list.where((item) => item.esPromocion).toList();
    }

    if (_selectedCategory != null && _selectedCategory!.isNotEmpty) {
      list = list.where((item) => item.coCat == _selectedCategory).toList();
    }

    // Ordenar: Promociones primero, luego alfabético
    list.sort((a, b) {
      if (a.esPromocion && !b.esPromocion) return -1;
      if (!a.esPromocion && b.esPromocion) return 1;
      return a.artDes.compareTo(b.artDes);
    });

    return list;
  }

  @override
  Widget build(BuildContext context) {
    final allFilteredItems = _getFilteredItems();
    final visibleItems = allFilteredItems.take(_displayedCount).toList();
    final hasMore = _displayedCount < allFilteredItems.length;

    return Scaffold(
      backgroundColor: AppColors.backgroundColor,
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Lista de Precios',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            Text(
              'Precios oficiales y stock en tiempo real',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _loadPriceList(forceRefresh: true),
          ),
          IconButton(
            tooltip: 'Compartir Excel',
            icon: _isExporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.share_rounded),
            onPressed: _isExporting ? null : _handleShareExcel,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isExporting ? null : _handleShareExcel,
        backgroundColor: const Color(0xFF10B981), // Verde WhatsApp/Excel
        foregroundColor: Colors.white,
        icon: _isExporting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : const Icon(Icons.table_chart_rounded),
        label: Text(_isExporting ? 'Exportando...' : 'Compartir Excel'),
      ),
      body: RefreshIndicator(
        onRefresh: () => _loadPriceList(forceRefresh: true),
        color: AppColors.primaryColor,
        child: CustomScrollView(
          controller: _scrollCtrl,
          slivers: [
            // Banner de Tasa BCV y Estado
            SliverToBoxAdapter(
              child: _buildBcvAndStatusBanner(),
            ),

            // Filtros interactivos
            SliverToBoxAdapter(
              child: _buildFilterSection(),
            ),

            // Barra de búsqueda con contador paginado
            SliverToBoxAdapter(
              child: _buildSearchBar(visibleItems.length, allFilteredItems.length),
            ),

            // Contenido principal
            if (_isLoading)
              const SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(color: AppColors.primaryColor),
                      SizedBox(height: 16),
                      Text(
                        'Consultando lista de precios oficial...',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              )
            else if (_errorMessage != null)
              SliverFillRemaining(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 48, color: AppColors.errorColor),
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: () => _loadPriceList(forceRefresh: true),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Reintentar'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryColor,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (allFilteredItems.isEmpty)
              const SliverFillRemaining(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(32.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.search_off_rounded, size: 54, color: AppColors.textMuted),
                        SizedBox(height: 12),
                        Text(
                          'No se encontraron artículos',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Intenta cambiar los filtros de sede, categoría o búsqueda.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      if (index == visibleItems.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.primaryColor,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  'Cargando más productos (${visibleItems.length} de ${allFilteredItems.length})...',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final item = visibleItems[index];
                      return _buildProductCard(item);
                    },
                    childCount: visibleItems.length + (hasMore ? 1 : 0),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Banner superior con la Tasa BCV y badge de estado offline si aplica
  Widget _buildBcvAndStatusBanner() {
    final bcvRate = _response?.meta.bcvRate ?? 0.0;
    final bcvDate = _response?.meta.bcvRateDate ?? '';

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.primaryColor,
            AppColors.primaryDark,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryColor.withValues(alpha: 0.18),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.currency_exchange_rounded, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'TASA OFICIAL BCV',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.8,
                      color: Colors.white70,
                    ),
                  ),
                  Text(
                    bcvRate > 0 ? _bsFmt.format(bcvRate) : 'Consultando...',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (bcvDate.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                bcvDate,
                style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w500),
              ),
            ),
          if (_isOffline)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.warningColor,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                children: [
                  Icon(Icons.cloud_off_rounded, size: 14, color: Colors.white),
                  SizedBox(width: 4),
                  Text(
                    'OFFLINE',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Selector de filtros (Sede, Modalidad de precio, Switches y Moneda)
  Widget _buildFilterSection() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Fila 1: Selector de Almacén / Sede
          Row(
            children: [
              const Icon(Icons.store_mall_directory_rounded, size: 18, color: AppColors.primaryColor),
              const SizedBox(width: 6),
              const Text(
                'Sede / Stock:',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
              const Spacer(),
              _buildWarehouseSegment(),
            ],
          ),
          const Divider(height: 16, color: AppColors.dividerColor),

          // Fila 2: Modalidad de Precio (Contado, Crédito, 4 Precios)
          Row(
            children: [
              const Icon(Icons.monetization_on_rounded, size: 18, color: AppColors.secondaryColor),
              const SizedBox(width: 6),
              const Text(
                'Modalidad:',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
              const Spacer(),
              _buildPriceTypeDropdown(),
            ],
          ),
          const Divider(height: 16, color: AppColors.dividerColor),

          // Fila 3: Chips de filtro (Stock > 0, Promociones, Moneda)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  selected: _inStockOnly,
                  label: const Text('Solo con Stock'),
                  avatar: Icon(
                    _inStockOnly ? Icons.check_circle_rounded : Icons.inventory_rounded,
                    size: 16,
                  ),
                  selectedColor: AppColors.primaryColor.withValues(alpha: 0.15),
                  checkmarkColor: AppColors.primaryColor,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    color: _inStockOnly ? AppColors.primaryColor : AppColors.textSecondary,
                    fontWeight: _inStockOnly ? FontWeight.bold : FontWeight.normal,
                  ),
                  onSelected: (val) {
                    setState(() => _inStockOnly = val);
                    _loadPriceList();
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  selected: _promoOnly,
                  label: const Text('Promociones'),
                  avatar: const Icon(Icons.local_offer_rounded, size: 16, color: Colors.orange),
                  selectedColor: Colors.orange.withValues(alpha: 0.18),
                  checkmarkColor: Colors.deepOrange,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    color: _promoOnly ? Colors.deepOrange : AppColors.textSecondary,
                    fontWeight: _promoOnly ? FontWeight.bold : FontWeight.normal,
                  ),
                  onSelected: (val) {
                    setState(() => _promoOnly = val);
                    _loadPriceList();
                  },
                ),
                const SizedBox(width: 8),
                // Toggle de visualización de moneda
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.backgroundColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.dividerColor),
                  ),
                  child: Row(
                    children: [
                      const Text('Ver: ', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                      DropdownButton<String>(
                        value: _currencyMode,
                        underline: const SizedBox(),
                        isDense: true,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                        items: const [
                          DropdownMenuItem(value: 'dual', child: Text('Dual (\$ / Bs)')),
                          DropdownMenuItem(value: 'usd', child: Text('Solo USD (\$)')),
                          DropdownMenuItem(value: 'bs', child: Text('Solo Bs')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _currencyMode = val);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWarehouseSegment() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.backgroundColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.dividerColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSegmentButton('01', 'Bqto (01)'),
          _buildSegmentButton('03', 'Ccs (03)'),
          _buildSegmentButton('ALL', 'Todas'),
        ],
      ),
    );
  }

  Widget _buildSegmentButton(String value, String label) {
    final isSelected = _selectedWarehouse == value;
    return InkWell(
      onTap: () {
        if (_selectedWarehouse != value) {
          setState(() => _selectedWarehouse = value);
          _loadPriceList();
        }
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryColor : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildPriceTypeDropdown() {
    return DropdownButton<String>(
      value: _selectedPriceType,
      underline: const SizedBox(),
      isDense: true,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.primaryColor),
      items: const [
        DropdownMenuItem(value: 'P3_P4', child: Text('Precios 3 y 4 (Crédito / Contado)')),
        DropdownMenuItem(value: 'P3', child: Text('Precio 3 (Crédito Bs)')),
        DropdownMenuItem(value: 'P4', child: Text('Precio 4 (Contado Bs)')),
      ],
      onChanged: (val) {
        if (val != null && val != _selectedPriceType) {
          setState(() => _selectedPriceType = val);
          _loadPriceList();
        }
      },
    );
  }

  /// Barra de búsqueda en vivo con contador de resultados paginados
  Widget _buildSearchBar(int visibleCount, int totalCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Column(
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Buscar por producto, código, marca...',
              hintStyle: const TextStyle(fontSize: 13, color: AppColors.textMuted),
              prefixIcon: const Icon(Icons.search_rounded, color: AppColors.primaryColor),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () => _searchCtrl.clear(),
                    )
                  : null,
              filled: true,
              fillColor: AppColors.cardColor,
              contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.dividerColor),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.dividerColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.primaryColor, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                visibleCount < totalCount
                    ? 'Mostrando $visibleCount de $totalCount artículos'
                    : 'Mostrando $totalCount artículos',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
              if (_response != null && _response!.categories.isNotEmpty)
                _buildCategoryFilterMenu(),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryFilterMenu() {
    return PopupMenuButton<String?>(
      initialValue: _selectedCategory,
      onSelected: (cat) {
        setState(() => _selectedCategory = cat);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: _selectedCategory != null ? AppColors.secondaryColor.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Icon(
              Icons.filter_list_rounded,
              size: 14,
              color: _selectedCategory != null ? AppColors.secondaryColor : AppColors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              _selectedCategory != null ? 'Categoría activa' : 'Filtrar categoría',
              style: TextStyle(
                fontSize: 11,
                fontWeight: _selectedCategory != null ? FontWeight.bold : FontWeight.normal,
                color: _selectedCategory != null ? AppColors.secondaryColor : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
      itemBuilder: (context) {
        final list = <PopupMenuEntry<String?>>[
          const PopupMenuItem<String?>(
            value: null,
            child: Text('Todas las categorías', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
          ),
          const PopupMenuDivider(),
        ];
        for (final cat in _response!.categories) {
          list.add(
            PopupMenuItem<String?>(
              value: cat.coCat,
              child: Text(
                '${cat.catDes} (${cat.count})',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          );
        }
        return list;
      },
    );
  }

  /// Tarjeta de producto con precios calculados y badges
  Widget _buildProductCard(PriceListItem item) {
    final bcv = _response?.meta.bcvRate ?? 1.0;

    return Card(
      color: AppColors.cardColor,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: item.esPromocion ? Colors.orange.withValues(alpha: 0.5) : AppColors.dividerColor,
          width: item.esPromocion ? 1.5 : 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cabecera: Código, Badges de Promo y Stock
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.backgroundColor,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.dividerColor),
                  ),
                  child: Text(
                    item.coArt.trim(),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (item.esPromocion)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.deepOrange,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'PROMO',
                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ),
                const Spacer(),
                // Badge de Stock
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: item.stockDisponible > 0
                        ? const Color(0xFF10B981).withValues(alpha: 0.12)
                        : Colors.grey.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.stockDisponible > 0 ? Icons.check_circle_rounded : Icons.cancel_rounded,
                        size: 13,
                        color: item.stockDisponible > 0 ? const Color(0xFF10B981) : Colors.grey,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        item.stockDisponible > 0
                            ? '${item.stockDisponible.toStringAsFixed(0)} disp.'
                            : 'Agotado',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: item.stockDisponible > 0 ? const Color(0xFF10B981) : Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Descripción del producto
            Text(
              item.artDes.trim(),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 4),

            // Metadata: Categoría / Marca
            if (item.catDes != null || item.marca != null)
              Row(
                children: [
                  if (item.catDes != null)
                    Text(
                      item.catDes!.trim(),
                      style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                    ),
                  if (item.catDes != null && item.marca != null)
                    const Text(' • ', style: TextStyle(color: AppColors.textMuted)),
                  if (item.marca != null)
                    Text(
                      item.marca!.trim(),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.secondaryColor),
                    ),
                ],
              ),
            const SizedBox(height: 10),

            // Cuadrícula de precios según la modalidad seleccionada
            _buildPricesGrid(item, bcv),
          ],
        ),
      ),
    );
  }

  /// Construye el bloque de precios según `_selectedPriceType` y `_currencyMode`
  Widget _buildPricesGrid(PriceListItem item, double bcv) {
    if (_selectedPriceType == 'P3') {
      final usd = item.precVta3 > 0 ? item.precVta3 : item.precUsd;
      final bs = item.precVta3Bs > 0 ? item.precVta3Bs : (usd * bcv);
      final sinIvaUsd = item.precVta3SinIva > 0 ? item.precVta3SinIva : usd;
      return _buildSinglePriceBox('PRECIO 3 (CRÉDITO BS)', usd, bs, sinIvaUsd);
    }

    if (_selectedPriceType == 'P4') {
      final usd = item.precVta4 > 0 ? item.precVta4 : item.precUsd;
      final bs = item.precVta4Bs > 0 ? item.precVta4Bs : (usd * bcv);
      final sinIvaUsd = item.precVta4SinIva > 0 ? item.precVta4SinIva : usd;
      return _buildSinglePriceBox('PRECIO 4 (CONTADO BS)', usd, bs, sinIvaUsd);
    }

    // Modalidad principal por defecto: Precios 3 y 4 (Crédito y Contado)
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.backgroundColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.dividerColor.withValues(alpha: 0.7)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildPriceCell('P3 (Crédito Bs)', item.precVta3, item.precVta3Bs, bcv),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildPriceCell('P4 (Contado Bs)', item.precVta4, item.precVta4Bs, bcv, isHighlight: true),
          ),
        ],
      ),
    );
  }

  Widget _buildSinglePriceBox(String label, double usd, double bs, double sinIvaUsd) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.primaryColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.primaryColor.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.primaryColor),
              ),
              if (sinIvaUsd > 0 && sinIvaUsd != usd)
                Text(
                  'Base: ${_usdFmt.format(sinIvaUsd)}',
                  style: const TextStyle(fontSize: 10, color: AppColors.textMuted),
                ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (_currencyMode == 'bs' || _currencyMode == 'dual')
                Text(
                  _bsFmt.format(bs),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.primaryColor),
                ),
              if (_currencyMode == 'usd' || _currencyMode == 'dual')
                Text(
                  _usdFmt.format(usd),
                  style: TextStyle(
                    fontSize: _currencyMode == 'usd' ? 16 : 12,
                    fontWeight: _currencyMode == 'usd' ? FontWeight.bold : FontWeight.w600,
                    color: _currencyMode == 'usd' ? AppColors.primaryColor : AppColors.textSecondary,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPriceCell(String label, double usd, double bs, double bcv, {bool isHighlight = false}) {
    final effectiveBs = bs > 0 ? bs : (usd * bcv);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isHighlight ? AppColors.primaryColor.withValues(alpha: 0.08) : Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isHighlight ? AppColors.primaryColor.withValues(alpha: 0.3) : AppColors.dividerColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: isHighlight ? AppColors.primaryColor : AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 3),
          if (_currencyMode == 'bs' || _currencyMode == 'dual')
            Text(
              _bsFmt.format(effectiveBs),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isHighlight ? AppColors.primaryColor : AppColors.textPrimary,
              ),
            ),
          if (_currencyMode == 'usd' || _currencyMode == 'dual')
            Text(
              _usdFmt.format(usd),
              style: TextStyle(
                fontSize: _currencyMode == 'usd' ? 13 : 11,
                color: AppColors.textSecondary,
                fontWeight: _currencyMode == 'usd' ? FontWeight.bold : FontWeight.normal,
              ),
            ),
        ],
      ),
    );
  }
}

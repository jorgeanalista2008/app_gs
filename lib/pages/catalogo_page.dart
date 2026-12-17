import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/text_normalize.dart';
import '../models/product_model.dart';
import '../repositories/producto_repository.dart';
import '../atoms/app_text_field.dart';

// Color BIALY
const Color bialyColor = Color(0xFF2DCCD3);

class CatalogoPage extends StatefulWidget {
  const CatalogoPage({super.key});

  @override
  State<CatalogoPage> createState() => _CatalogoPageState();
}

class _CatalogoPageState extends State<CatalogoPage> {
  final ProductoRepository _productoRepo = ProductoRepository();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _debounce;

  List<ProductoModel> _productosTodos = [];
  List<ProductoModel> _productosFiltrados = [];
  List<ProductoModel> _productosPaginados = [];
  bool _isLoading = true;
  String? _error;
  String _marcaFiltro = '';
  bool _soloConStock = true;

  /// Marcas (`des_col`) detectadas en el catálogo ya cargado, para sugerir
  /// mientras el vendedor escribe en el filtro de marca.
  List<String> get _marcasDisponibles {
    final marcas = <String>{};
    for (final p in _productosTodos) {
      if (p.desCol.trim().isNotEmpty) marcas.add(p.desCol.trim());
    }
    final lista = marcas.toList()..sort();
    return lista;
  }

  static const int _tamanoPagina = 25;
  int _paginaActual = 1;

  @override
  void initState() {
    super.initState();
    _loadProductos();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 250) {
      _cargarMas();
    }
  }

  List<ProductoModel> _ordenarProductos(List<ProductoModel> productos) {
    final bialy = productos.where((p) => p.desCol.toUpperCase() == 'BIALY').toList();
    final otros = productos.where((p) => p.desCol.toUpperCase() != 'BIALY').toList();
    return [...bialy, ...otros];
  }

  Future<void> _loadProductos() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      // 1. Pintar de inmediato lo que ya hay en SQLite — funciona offline,
      // no espera ningún chequeo de red.
      final locales = await _productoRepo.getProductosLocales();
      if (mounted) {
        setState(() {
          _productosTodos = _ordenarProductos(locales);
          _isLoading = false;
        });
        _aplicarFiltro();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Error al cargar productos: $e';
          _isLoading = false;
        });
      }
      return;
    }

    // 2. Sincronizar con la API si hay conexión, y refrescar cuando
    // termine. Un fallo acá no debe tapar el catálogo local ya pintado.
    try {
      await _productoRepo.sincronizarProductos();
      final actualizados = await _productoRepo.getProductosLocales();
      if (mounted) {
        setState(() => _productosTodos = _ordenarProductos(actualizados));
        _aplicarFiltro();
      }
    } catch (e) {
      print('⚠️ [CatalogoPage] error sincronizando catálogo: $e');
    }
  }

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _aplicarFiltro);
  }

  void _aplicarFiltro() {
    final query = normalizeText(_searchController.text);
    List<ProductoModel> lista;
    if (query.length < 2) {
      lista = List.of(_productosTodos);
    } else {
      lista = _productosTodos.where((p) {
        return normalizeText(p.artDes).contains(query) ||
            normalizeText(p.coArt).contains(query) ||
            normalizeText(p.desCol).contains(query) ||
            normalizeText(p.catDes).contains(query) ||
            normalizeText(p.linDes).contains(query);
      }).toList();
    }

    final marcaQuery = normalizeText(_marcaFiltro);
    if (marcaQuery.isNotEmpty) {
      lista = lista.where((p) => normalizeText(p.desCol).contains(marcaQuery)).toList();
    }

    if (_soloConStock) {
      lista = lista.where((p) => p.tieneStock).toList();
    }

    setState(() {
      _productosFiltrados = lista;
      _paginaActual = 1;
      _actualizarPaginacion();
    });
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
  }

  void _actualizarPaginacion() {
    final fin = math.min(_paginaActual * _tamanoPagina, _productosFiltrados.length);
    _productosPaginados = _productosFiltrados.sublist(0, fin);
  }

  void _cargarMas() {
    if (_productosPaginados.length < _productosFiltrados.length) {
      setState(() {
        _paginaActual++;
        _actualizarPaginacion();
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: const Text('Catálogo'),
        backgroundColor: AppColors.primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.white,
            child: AppTextField(
              controller: _searchController,
              labelText: 'Buscar producto',
              hintText: 'Nombre, código, marca o categoría...',
              icon: Icons.search,
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        _aplicarFiltro();
                      },
                    )
                  : null,
              onChanged: _onSearchChanged,
              onSubmitted: (_) => _aplicarFiltro(),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            color: Colors.white,
            child: Row(
              children: [
                Expanded(child: _buildFiltroMarca()),
                if (_marcaFiltro.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    tooltip: 'Quitar filtro de marca',
                    onPressed: () {
                      setState(() => _marcaFiltro = '');
                      _aplicarFiltro();
                    },
                  ),
                ],
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            color: Colors.white,
            width: double.infinity,
            child: FilterChip(
              label: const Text('Solo con stock', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              avatar: Icon(
                _soloConStock ? Icons.inventory : Icons.inventory_outlined,
                size: 16,
                color: _soloConStock ? Colors.white : Colors.green[700],
              ),
              selected: _soloConStock,
              selectedColor: Colors.green[700],
              backgroundColor: Colors.grey[100],
              showCheckmark: false,
              labelStyle: TextStyle(color: _soloConStock ? Colors.white : AppColors.textPrimary),
              onSelected: (sel) {
                setState(() => _soloConStock = sel);
                _aplicarFiltro();
              },
            ),
          ),
          Expanded(child: _buildContent()),
        ],
      ),
    );
  }

  Widget _buildFiltroMarca() {
    return Autocomplete<String>(
      initialValue: TextEditingValue(text: _marcaFiltro),
      optionsBuilder: (TextEditingValue value) {
        if (value.text.isEmpty) return const Iterable<String>.empty();
        final q = normalizeText(value.text);
        return _marcasDisponibles.where((m) => normalizeText(m).contains(q));
      },
      onSelected: (marca) {
        setState(() => _marcaFiltro = marca);
        _aplicarFiltro();
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          decoration: InputDecoration(
            labelText: 'Filtrar por marca',
            hintText: 'Ej. BIALY...',
            prefixIcon: const Icon(Icons.sell_outlined, size: 20),
            border: const UnderlineInputBorder(),
            isDense: true,
          ),
          onChanged: (text) {
            _marcaFiltro = text;
            _onSearchChanged(text);
          },
          onSubmitted: (_) => _aplicarFiltro(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220, minWidth: 200),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final marca = options.elementAt(index);
                  return ListTile(
                    dense: true,
                    title: Text(marca, style: const TextStyle(fontSize: 13)),
                    onTap: () => onSelected(marca),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primaryColor));
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline, size: 60, color: Colors.grey[400]),
              const SizedBox(height: 16),
              Text(_error!, style: TextStyle(color: Colors.grey[600]), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: _loadProductos, child: const Text('Reintentar')),
            ],
          ),
        ),
      );
    }

    if (_productosFiltrados.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.inventory_2_outlined, size: 80, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text(
              _searchController.text.isEmpty
                  ? (_productosTodos.isEmpty
                      ? 'No hay productos disponibles. Conéctate a internet para cargarlos.'
                      : 'No hay productos disponibles')
                  : 'No se encontraron productos',
              style: TextStyle(fontSize: 15, color: Colors.grey[500]),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    final hayMas = _productosPaginados.length < _productosFiltrados.length;

    return RefreshIndicator(
      onRefresh: _loadProductos,
      color: AppColors.primaryColor,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.inventory, size: 16, color: Colors.grey[600]),
                const SizedBox(width: 8),
                Text(
                  'Mostrando ${_productosPaginados.length} de ${_productosFiltrados.length}',
                  style: TextStyle(fontSize: 13, color: Colors.grey[600], fontWeight: FontWeight.w500),
                ),
                const Spacer(),
                if (_productosFiltrados.any((p) => p.desCol.toUpperCase() == 'BIALY'))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: bialyColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'BIALY: ${_productosFiltrados.where((p) => p.desCol.toUpperCase() == "BIALY").length}',
                      style: TextStyle(fontSize: 11, color: bialyColor, fontWeight: FontWeight.bold),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _productosPaginados.length + (hayMas ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= _productosPaginados.length) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator(color: AppColors.primaryColor)),
                  );
                }
                return _buildProductoRow(_productosPaginados[index]);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductoRow(ProductoModel producto) {
    final esBialy = producto.desCol.toUpperCase() == 'BIALY';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: esBialy ? 3 : 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: esBialy ? BorderSide(color: bialyColor, width: 1.5) : BorderSide.none,
      ),
      child: InkWell(
        onTap: () => _mostrarDetalleProducto(producto),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Thumbnail
              GestureDetector(
                onTap: () => _mostrarGaleria(producto),
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.primaryColor.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: producto.imagen1Url.isNotEmpty
                        ? Image.network(
                            producto.imagen1Url,
                            fit: BoxFit.cover,
                            width: 56,
                            height: 56,
                            errorBuilder: (context, error, stackTrace) => Icon(
                              Icons.inventory_2,
                              color: AppColors.primaryColor.withValues(alpha: 0.3),
                              size: 28,
                            ),
                          )
                        : Icon(
                            Icons.inventory_2,
                            color: AppColors.primaryColor.withValues(alpha: 0.3),
                            size: 28,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 10),

              // Info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      producto.artDes,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: esBialy ? bialyColor : AppColors.textPrimary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          producto.coArt,
                          style: TextStyle(fontSize: 10.5, color: Colors.grey[500]),
                        ),
                        if (producto.desCol.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: esBialy ? bialyColor.withValues(alpha: 0.12) : Colors.blue.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              producto.desCol,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: esBialy ? bialyColor : Colors.blue.shade700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Precio + stock
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '\$${producto.precVta1.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: esBialy ? bialyColor : AppColors.primaryColor,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: producto.tieneStock ? Colors.green.withValues(alpha: 0.1) : Colors.red.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      producto.tieneStock ? '${producto.stockAct} ${producto.uniVenta}' : 'AGOT',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: producto.tieneStock ? Colors.green.shade700 : Colors.red.shade700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 20, color: Colors.grey[400]),
            ],
          ),
        ),
      ),
    );
  }

  void _mostrarGaleria(ProductoModel producto) {
    final imagenes = producto.imagenesUrls;
    if (imagenes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay imágenes disponibles')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => _GaleriaPage(producto: producto, imagenes: imagenes),
      ),
    );
  }

  void _mostrarDetalleProducto(ProductoModel producto) {
    final esBialy = producto.desCol.toUpperCase() == 'BIALY';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          maxChildSize: 0.9,
          minChildSize: 0.4,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.all(24),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (esBialy)
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: bialyColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.star_rounded, color: Colors.white, size: 20),
                          SizedBox(width: 8),
                          Text(
                            'PRODUCTO DESTACADO BIALY',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  Text(
                    producto.artDes,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: esBialy ? bialyColor : AppColors.textPrimary,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppColors.primaryColor.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          producto.coArt,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primaryColor),
                        ),
                      ),
                      if (producto.desCol.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: esBialy ? bialyColor.withValues(alpha: 0.08) : Colors.grey[100],
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            producto.desCol,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: esBialy ? bialyColor : Colors.grey[700],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Divider(),
                  const SizedBox(height: 20),
                  _buildPreciosSection(producto),
                  const SizedBox(height: 24),
                  _buildDetailCard(producto),
                  const SizedBox(height: 20),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDetailCard(ProductoModel producto) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[100]!),
      ),
      child: Column(
        children: [
          _buildDetailRow(Icons.category_outlined, 'Marca', producto.linDes),
          _buildDetailRow(Icons.label_outline, 'Categoría', producto.catDes),
          _buildDetailRow(Icons.location_on_outlined, 'Ubicación', producto.ubicacion),
          _buildDetailRow(Icons.straighten, 'Unidad de venta', producto.uniVenta),
          _buildDetailRow(
            Icons.inventory_2_outlined,
            'Stock',
            producto.tieneStock ? '${producto.stockAct} ${producto.uniVenta}' : 'Agotado',
          ),
          _buildDetailRow(Icons.point_of_sale_outlined, 'Última venta', producto.ultimaVenta),
          _buildDetailRow(Icons.receipt_outlined, 'Tipo de impuesto', producto.tipoImpuestoDesc),
        ],
      ),
    );
  }

  Widget _buildDetailRow(IconData icon, String label, String value) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: AppColors.primaryColor.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: AppColors.primaryColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[500])),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreciosSection(ProductoModel producto) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primaryColor.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Precios de Venta', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 12),
          Row(
            children: [
              _buildPrecioCard('Precio 1', producto.precVta1),
              const SizedBox(width: 8),
              _buildPrecioCard('Precio 2', producto.precVta2),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _buildPrecioCard('Precio 3', producto.precVta3),
              const SizedBox(width: 8),
              _buildPrecioCard('Precio 4', producto.precVta4),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPrecioCard(String label, double precio) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey[200]!),
        ),
        child: Column(
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[500])),
            const SizedBox(height: 4),
            Text('\$${precio.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GALERÍA DE IMÁGENES
// ─────────────────────────────────────────────────────────────────────────────
class _GaleriaPage extends StatefulWidget {
  final ProductoModel producto;
  final List<String> imagenes;

  const _GaleriaPage({required this.producto, required this.imagenes});

  @override
  State<_GaleriaPage> createState() => _GaleriaPageState();
}

class _GaleriaPageState extends State<_GaleriaPage> {
  int _currentIndex = 0;
  final PageController _pageController = PageController();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.producto.artDes,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14),
            ),
            Text(
              '${_currentIndex + 1} de ${widget.imagenes.length}',
              style: TextStyle(fontSize: 12, color: Colors.grey[400]),
            ),
          ],
        ),
        elevation: 0,
      ),
      body: PageView.builder(
        controller: _pageController,
        itemCount: widget.imagenes.length,
        onPageChanged: (index) {
          setState(() => _currentIndex = index);
        },
        itemBuilder: (context, index) {
          return Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Image.network(
                widget.imagenes[index],
                fit: BoxFit.contain,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) return child;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(
                        color: Colors.white,
                        value: loadingProgress.expectedTotalBytes != null
                            ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
                            : null,
                      ),
                      const SizedBox(height: 16),
                      Text('Cargando...', style: TextStyle(color: Colors.grey[400])),
                    ],
                  );
                },
                errorBuilder: (context, error, stackTrace) {
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.broken_image, size: 80, color: Colors.grey[600]),
                      const SizedBox(height: 16),
                      Text('No se pudo cargar la imagen', style: TextStyle(color: Colors.grey[400])),
                      const SizedBox(height: 8),
                      Text(
                        'Imagen ${index + 1} de ${widget.imagenes.length}',
                        style: TextStyle(color: Colors.grey[600], fontSize: 12),
                      ),
                      const SizedBox(height: 16),
                      TextButton(
                        onPressed: () => setState(() {}),
                        child: const Text('Reintentar', style: TextStyle(color: Colors.white)),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: Container(
        color: Colors.black,
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(widget.imagenes.length, (index) {
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _currentIndex == index ? Colors.white : Colors.grey[600],
              ),
            );
          }),
        ),
      ),
    );
  }
}

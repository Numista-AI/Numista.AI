import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/guest_seed_service.dart';
import '../services/melt_value_service.dart';
import '../theme/numista_theme.dart';
import '../widgets/auth_gate.dart';

/// In-memory "Test Your Own Coin" sheet available inside Browse Demo.
/// Supports picking from the bundled US catalog JSON or manual coin entry,
/// computes client-side melt/face valuation preview via [MeltValueService]
/// (0 Firestore writes, 0 paid AI calls), and persists up to 3 test coins
/// for automatic carry-over upon Free account signup.
class DemoTryCoinSheet extends StatefulWidget {
  final Map<String, double> spotPrices;
  final Future<List<Map<String, dynamic>>> Function()? catalogLoaderOverride;

  const DemoTryCoinSheet({
    super.key,
    this.spotPrices = const {},
    this.catalogLoaderOverride,
  });

  static Future<bool?> show(
    BuildContext context, {
    Map<String, double> spotPrices = const {},
    Future<List<Map<String, dynamic>>> Function()? catalogLoaderOverride,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (_) => DemoTryCoinSheet(
        spotPrices: spotPrices,
        catalogLoaderOverride: catalogLoaderOverride,
      ),
    );
  }

  @override
  State<DemoTryCoinSheet> createState() => _DemoTryCoinSheetState();
}

class _DemoTryCoinSheetState extends State<DemoTryCoinSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  // Catalog state
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _catalogMintCtrl = TextEditingController();
  final TextEditingController _catalogConditionCtrl = TextEditingController(text: 'Circulated');
  final TextEditingController _catalogQtyCtrl = TextEditingController(text: '1');
  List<Map<String, dynamic>> _catalogCoins = [];
  List<Map<String, dynamic>> _filteredCatalog = [];
  Map<String, dynamic>? _selectedCatalog;
  bool _loadingCatalog = true;

  // Manual entry state
  final TextEditingController _yearCtrl = TextEditingController(text: '1921');
  final TextEditingController _countryCtrl = TextEditingController(text: 'United States');
  final TextEditingController _seriesCtrl = TextEditingController(text: 'Morgan Dollar');
  final TextEditingController _denomCtrl = TextEditingController(text: 'Dollar \$1');
  final TextEditingController _mintCtrl = TextEditingController(text: 'P');
  final TextEditingController _conditionCtrl = TextEditingController(text: 'MS-63');
  final TextEditingController _metalCtrl = TextEditingController(text: '0.900 Silver');
  final TextEditingController _qtyCtrl = TextEditingController(text: '1');

  String? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (mounted) setState(() => _error = null);
    });
    _searchCtrl.addListener(_applySearch);
    for (final c in [
      _catalogQtyCtrl,
      _yearCtrl,
      _seriesCtrl,
      _denomCtrl,
      _metalCtrl,
      _qtyCtrl,
    ]) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
    _loadCatalog();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    _catalogMintCtrl.dispose();
    _catalogConditionCtrl.dispose();
    _catalogQtyCtrl.dispose();
    _yearCtrl.dispose();
    _countryCtrl.dispose();
    _seriesCtrl.dispose();
    _denomCtrl.dispose();
    _mintCtrl.dispose();
    _conditionCtrl.dispose();
    _metalCtrl.dispose();
    _qtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    try {
      final List<Map<String, dynamic>> entries;
      if (widget.catalogLoaderOverride != null) {
        entries = await widget.catalogLoaderOverride!();
      } else {
        final jsonStr = await rootBundle.loadString('assets/catalog/catalog_public_v1.json');
        final raw = jsonDecode(jsonStr) as List<dynamic>;
        entries = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
      final coinsOnly = entries
          .where((e) =>
              (e['type'] ?? 'coin').toString() == 'coin' &&
              RegExp(r'^\d{4}$').hasMatch((e['year'] ?? '').toString().trim()))
          .toList();
      if (!mounted) return;
      setState(() {
        _catalogCoins = coinsOnly;
        _filteredCatalog = coinsOnly.take(40).toList();
        _selectedCatalog = coinsOnly.isNotEmpty ? coinsOnly.first : null;
        if (_selectedCatalog != null) {
          _catalogMintCtrl.text = (_selectedCatalog!['mint_mark_on_coin'] ?? '').toString();
        }
        _loadingCatalog = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCatalog = false);
    }
  }

  void _applySearch() {
    final q = _searchCtrl.text.trim().toLowerCase();
    setState(() {
      if (q.isEmpty) {
        _filteredCatalog = _catalogCoins.take(40).toList();
      } else {
        _filteredCatalog = _catalogCoins
            .where((e) {
              final hay = [
                e['name'] ?? '',
                e['series'] ?? '',
                e['year'] ?? '',
                e['denomination'] ?? '',
                e['nac_code'] ?? '',
              ].join(' ').toLowerCase();
              return hay.contains(q);
            })
            .take(40)
            .toList();
      }
    });
  }

  Map<String, dynamic>? _activeCandidateMap() {
    if (_tabCtrl.index == 0) {
      final sel = _selectedCatalog;
      if (sel == null) return null;
      final qty = (int.tryParse(_catalogQtyCtrl.text.trim()) ?? 1).clamp(1, 999);
      final weightG = (sel['weight_g'] as num?)?.toDouble();
      return {
        'Year': (sel['year'] ?? '').toString().trim(),
        'Country': 'United States',
        'Program/Series': (sel['series'] ?? sel['name'] ?? '').toString().trim(),
        'Denomination': (sel['denomination'] ?? '').toString().trim(),
        'Mint Mark': _catalogMintCtrl.text.trim(),
        'Condition': _catalogConditionCtrl.text.trim().isEmpty
            ? 'Circulated'
            : _catalogConditionCtrl.text.trim(),
        'Metal Content': (sel['composition'] ?? '').toString().trim(),
        'Quantity': '$qty',
        if ((sel['nac_code'] ?? '').toString().isNotEmpty) 'nac_code': sel['nac_code'].toString(),
        if (weightG != null && weightG > 0) 'weight_g': weightG,
      };
    }

    final qty = (int.tryParse(_qtyCtrl.text.trim()) ?? 1).clamp(1, 999);
    return {
      'Year': _yearCtrl.text.trim(),
      'Country': _countryCtrl.text.trim().isEmpty ? 'United States' : _countryCtrl.text.trim(),
      'Program/Series': _seriesCtrl.text.trim(),
      'Denomination': _denomCtrl.text.trim(),
      'Mint Mark': _mintCtrl.text.trim(),
      'Condition': _conditionCtrl.text.trim().isEmpty ? 'Circulated' : _conditionCtrl.text.trim(),
      'Metal Content': _metalCtrl.text.trim(),
      'Quantity': '$qty',
    };
  }

  _PreviewValuation _computePreview(Map<String, dynamic> data) {
    final denom = (data['Denomination'] ?? '').toString();
    final series = (data['Program/Series'] ?? '').toString();
    final metalContent = (data['Metal Content'] ?? '').toString();
    final qty = int.tryParse((data['Quantity'] ?? '1').toString()) ?? 1;

    final metal = MeltValueService.metalOf(
      metalContent: metalContent,
      denomination: denom,
      programSeries: series,
      coinData: data,
    );
    final faceVal = MeltValueService.parseFaceValue(denom, qty: qty);
    final meltVal = MeltValueService.compute(
      metalContent: metalContent,
      denomination: denom,
      spotPrices: widget.spotPrices,
      programSeries: series,
      qty: qty,
      coinData: data,
    );

    if (meltVal != null) {
      final headline = 'Est. Melt Value: \$${meltVal.toStringAsFixed(2)}';
      final sub = faceVal > 0 ? 'Face Value: \$${faceVal.toStringAsFixed(2)}' : null;
      return _PreviewValuation(
        headline: headline,
        subtitle: sub,
        meltValueDisplay: '\$${meltVal.toStringAsFixed(2)}',
      );
    }

    if (metal != null) {
      final metalTitle = '${metal[0].toUpperCase()}${metal.substring(1)}';
      final headline = 'Precious Metal: $metalTitle';
      final sub = faceVal > 0
          ? 'Spot prices offline — Face Value: \$${faceVal.toStringAsFixed(2)}'
          : 'Spot prices offline (Catalog Match)';
      return _PreviewValuation(
        headline: headline,
        subtitle: sub,
        meltValueDisplay: 'Pending',
      );
    }

    final headline = faceVal > 0
        ? 'Face Value: \$${faceVal.toStringAsFixed(2)}'
        : 'Catalog Match';
    return _PreviewValuation(
      headline: headline,
      subtitle: null,
      meltValueDisplay: 'N/A',
    );
  }

  Future<void> _submit() async {
    if (GuestSeedService.demoTestCoinCount >= GuestSeedService.maxDemoTestCoins) {
      setState(() => _error = 'Free test limit reached (3/3).');
      return;
    }
    final candidate = _activeCandidateMap();
    if (candidate == null) {
      setState(() => _error = 'Select a coin or complete required fields.');
      return;
    }
    final yearStr = (candidate['Year'] ?? '').toString();
    final denomStr = (candidate['Denomination'] ?? '').toString();
    final seriesStr = (candidate['Program/Series'] ?? '').toString();
    if (!RegExp(r'^\d{4}$').hasMatch(yearStr)) {
      setState(() => _error = 'Please enter a valid 4-digit year, such as 1921.');
      return;
    }
    if (seriesStr.isEmpty || denomStr.isEmpty) {
      setState(() => _error = 'Series/name and denomination are required.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    final preview = _computePreview(candidate);
    candidate['Melt Value'] = preview.meltValueDisplay;
    candidate['AI Estimated Value'] = 'Pending';

    final ok = await GuestSeedService.addDemoTestCoin(candidate);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _submitting = false;
        _error = 'Free test limit reached (3/3). Create a free account to add more.';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final used = GuestSeedService.demoTestCoinCount;
    final atCap = used >= GuestSeedService.maxDemoTestCoins;
    final candidate = _activeCandidateMap();
    final preview = candidate != null ? _computePreview(candidate) : null;

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Test Your Own Coin',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: atCap
                          ? const Color(0xFFFEF3C7)
                          : const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '$used of ${GuestSeedService.maxDemoTestCoins} free test coins used',
                      style: TextStyle(
                        fontSize: NumistaTheme.textCaption,
                        fontWeight: FontWeight.w700,
                        color: atCap
                            ? const Color(0xFF92400E)
                            : const Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TabBar(
                controller: _tabCtrl,
                labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                tabs: const [
                  Tab(text: 'Pick from Catalog'),
                  Tab(text: 'Quick Manual Entry'),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: TabBarView(
                  controller: _tabCtrl,
                  children: [
                    _buildCatalogTab(),
                    _buildManualTab(),
                  ],
                ),
              ),
              if (preview != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        preview.headline,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      if (preview.subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          preview.subtitle!,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      const Text(
                        'Preview estimate (melt & catalog data only). Create a free account for AI photo grading, Greysheet market pricing, and permanent vault storage.',
                        style: TextStyle(
                          fontSize: 14,
                          color: Color(0xFF475569),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFFDC2626),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (atCap)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('demo_test_limit_signup_btn'),
                    onPressed: () {
                      Navigator.of(context).pop(false);
                      AuthGate.navigateTo(context, initialAuthTab: 1);
                    },
                    icon: const Icon(Icons.person_add_alt_1_outlined),
                    label: const Text(
                      'Create Free Account (Up to 10 Items Free)',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                )
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
                      child: const Text('Cancel', style: TextStyle(fontSize: 14)),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      key: const Key('demo_add_test_coin_btn'),
                      onPressed: _submitting ? null : _submit,
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text(
                        'Add to Demo Vault',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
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

  Widget _buildCatalogTab() {
    if (_loadingCatalog) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final tight = constraints.maxHeight < 220;
        final listWidget = _filteredCatalog.isEmpty
            ? const Center(
                child: Text(
                  'No matching US coins found. Try Quick Manual Entry.',
                  style: TextStyle(fontSize: 14),
                ),
              )
            : ListView.separated(
                itemCount: _filteredCatalog.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final item = _filteredCatalog[i];
                  final selected = identical(item, _selectedCatalog) ||
                      (item['nac_code'] != null &&
                          item['nac_code'] == _selectedCatalog?['nac_code']);
                  final title = (item['name'] ??
                          '${item['year'] ?? ''} ${item['series'] ?? ''}')
                      .toString();
                  final subParts = <String>[
                    (item['denomination'] ?? '').toString().trim(),
                    (item['composition'] ?? '').toString().trim(),
                  ].where((s) => s.isNotEmpty).toList();
                  final sub = subParts.join(' • ');
                  return ListTile(
                    dense: true,
                    selected: selected,
                    selectedTileColor: const Color(0xFFDBEAFE),
                    title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    subtitle: Text(sub, style: const TextStyle(fontSize: 14)),
                    onTap: () {
                      setState(() {
                        _selectedCatalog = item;
                        _catalogMintCtrl.text =
                            (item['mint_mark_on_coin'] ?? '').toString();
                      });
                    },
                  );
                },
              );

        final searchBox = TextField(
          key: const Key('demo_catalog_search_field'),
          controller: _searchCtrl,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search year, series, denomination (e.g., 1921 Morgan)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        );

        final attrsRow = Row(
          children: [
            Expanded(
              child: TextField(
                controller: _catalogMintCtrl,
                decoration: const InputDecoration(
                  labelText: 'Mint Mark',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _catalogConditionCtrl,
                decoration: const InputDecoration(
                  labelText: 'Condition / Grade',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 80,
              child: TextField(
                controller: _catalogQtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Qty',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        );

        if (tight) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                searchBox,
                const SizedBox(height: 8),
                SizedBox(height: 110, child: listWidget),
                const SizedBox(height: 8),
                attrsRow,
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            searchBox,
            const SizedBox(height: 10),
            Expanded(child: listWidget),
            const SizedBox(height: 8),
            attrsRow,
          ],
        );
      },
    );
  }

  Widget _buildManualTab() {
    return SingleChildScrollView(
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  key: const Key('demo_manual_year_field'),
                  controller: _yearCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Year *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('demo_manual_series_field'),
                  controller: _seriesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Program / Series *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('demo_manual_denom_field'),
                  controller: _denomCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Denomination *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('demo_manual_metal_field'),
                  controller: _metalCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Metal Content',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _countryCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Country',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _mintCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Mint',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _conditionCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Condition',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 70,
                child: TextField(
                  controller: _qtyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Qty',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewValuation {
  final String headline;
  final String? subtitle;
  final String meltValueDisplay;

  const _PreviewValuation({
    required this.headline,
    this.subtitle,
    required this.meltValueDisplay,
  });
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../models/inventory_container_model.dart';
import '../services/auth_service.dart';
import '../services/guest_seed_service.dart';
import '../services/physical_inventory_service.dart';

/// Reusable 60+ open-box picker allowing users to add multiple selected coins
/// into an existing OPEN container or create a new OPEN box inline.
class PickBoxToAddDialog extends StatefulWidget {
  final int itemCount;
  final List<InventoryContainer>? initialOpenContainersForTest;
  final PhysicalInventoryService? service;

  const PickBoxToAddDialog({
    super.key,
    required this.itemCount,
    this.initialOpenContainersForTest,
    this.service,
  });

  static Future<InventoryContainer?> show(
    BuildContext context, {
    required int itemCount,
    List<InventoryContainer>? initialOpenContainersForTest,
    PhysicalInventoryService? service,
  }) {
    return showDialog<InventoryContainer>(
      context: context,
      builder: (ctx) => PickBoxToAddDialog(
        itemCount: itemCount,
        initialOpenContainersForTest: initialOpenContainersForTest,
        service: service,
      ),
    );
  }

  @override
  State<PickBoxToAddDialog> createState() => _PickBoxToAddDialogState();
}

class _PickBoxToAddDialogState extends State<PickBoxToAddDialog> {
  static const Color _ink = Color(0xFF0F172A);
  static const Color _mutedInk = Color(0xFF475569);
  static const Color _primary = Color(0xFF1B365D);
  static const Color _green = Color(0xFF15803D);

  bool _loading = true;
  bool _creatingNew = false;
  bool _savingNew = false;
  String? _errorText;
  List<InventoryContainer> _openContainers = const [];

  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _locCtrl = TextEditingController();

  PhysicalInventoryService get _service =>
      widget.service ?? PhysicalInventoryService();

  @override
  void initState() {
    super.initState();
    _loadContainers();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _locCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadContainers() async {
    if (widget.initialOpenContainersForTest != null) {
      setState(() {
        _openContainers = widget.initialOpenContainersForTest!
            .where((c) => c.isOpen)
            .toList();
        _loading = false;
        _creatingNew = _openContainers.isEmpty;
      });
      return;
    }

    try {
      final snap = await FirebaseFirestore.instance
          .collection('${AuthService.userDocPath}/inventory_containers')
          .get();
      final list = snap.docs
          .map((d) => InventoryContainer.fromMap(d.id, d.data()))
          .where((c) => c.isOpen)
          .toList()
        ..sort((a, b) => a.code.compareTo(b.code));
      if (!mounted) return;
      setState(() {
        _openContainers = list;
        _loading = false;
        _creatingNew = list.isEmpty;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = 'Could not load open containers: $e';
      });
    }
  }

  Future<void> _createAndReturnNewBox() async {
    if (GuestSeedService.isBrowseDemoMode) {
      setState(() {
        _errorText = 'Creating boxes is disabled in Browse Demo Mode.';
      });
      return;
    }
    final code = _codeCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    final loc = _locCtrl.text.trim();
    if (code.isEmpty || name.isEmpty) {
      setState(() {
        _errorText = 'Box code and name are required.';
      });
      return;
    }

    setState(() {
      _savingNew = true;
      _errorText = null;
    });
    try {
      final created = await _service.createContainer(
        code: code,
        name: name,
        type: 'Box',
        storageLocation: loc,
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingNew = false;
        _errorText = 'Failed to create box: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isCompact = screen.width < 520;
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: AlertDialog(
        insetPadding: isCompact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 14)
            : const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        title: Text(
          'Add ${widget.itemCount} Selected to Box',
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 540,
            maxHeight: (screen.height * 0.62).clamp(240.0, 560.0),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else ...[
                  if (_errorText != null) ...[
                    Text(
                      _errorText!,
                      style: const TextStyle(
                        fontSize: 18,
                        color: Color(0xFFB91C1C),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (!_creatingNew && _openContainers.isNotEmpty) ...[
                    const Text(
                      'Choose an OPEN box / container:',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final c in _openContainers) ...[
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 56),
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            side: const BorderSide(color: _ink, width: 1.4),
                          ),
                          onPressed: () => Navigator.of(context).pop(c),
                          child: Text(
                            '${c.code} · ${c.name} (${c.storageLocation.isEmpty ? "Unassigned" : c.storageLocation})',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: _ink,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(0, 56),
                          backgroundColor: _primary,
                          foregroundColor: Colors.white,
                          textStyle: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: () => setState(() => _creatingNew = true),
                        icon: const Icon(Icons.add_box_outlined),
                        label: const Text('+ New Open Box'),
                      ),
                    ),
                  ] else ...[
                    const Text(
                      'Create a New OPEN Box:',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _codeCtrl,
                      style: const TextStyle(fontSize: 18, color: _ink),
                      decoration: const InputDecoration(
                        labelText: 'Box Code (e.g. BOX-012)',
                        labelStyle: TextStyle(fontSize: 18, color: _mutedInk),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _nameCtrl,
                      style: const TextStyle(fontSize: 18, color: _ink),
                      decoration: const InputDecoration(
                        labelText: 'Box Name (e.g. Morgan Sets Box 1)',
                        labelStyle: TextStyle(fontSize: 18, color: _mutedInk),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _locCtrl,
                      style: const TextStyle(fontSize: 18, color: _ink),
                      decoration: const InputDecoration(
                        labelText: 'Storage Location (e.g. Vault Shelf C)',
                        labelStyle: TextStyle(fontSize: 18, color: _mutedInk),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (_openContainers.isNotEmpty)
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 56),
                              textStyle: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: _savingNew
                                ? null
                                : () => setState(() => _creatingNew = false),
                            child: const Text('Back to Open Boxes'),
                          ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(0, 56),
                            backgroundColor: _green,
                            foregroundColor: Colors.white,
                            textStyle: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onPressed: _savingNew ? null : _createAndReturnNewBox,
                          child: Text(
                            _savingNew
                                ? 'Creating Box...'
                                : 'Create Box & Add ${widget.itemCount}',
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 56),
              textStyle: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}

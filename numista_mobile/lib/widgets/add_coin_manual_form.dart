import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../constants/denomination_canon.dart';
import '../services/coin_data_normalizer.dart';
import '../utils/mint_helpers.dart';
import '../utils/web_input_helper.dart';

class AddCoinManualForm extends StatefulWidget {
  final Function(Map<String, dynamic>) onSubmit;
  final bool isProcessing;

  const AddCoinManualForm({
    super.key,
    required this.onSubmit,
    this.isProcessing = false,
  });

  @override
  State<AddCoinManualForm> createState() => _AddCoinManualFormState();
}

class _AddCoinManualFormState extends State<AddCoinManualForm> {
  final _formKey = GlobalKey<FormState>();

  // ── Persistent controllers (created in initState, disposed in dispose) ──────
  late final TextEditingController _yearCtrl;
  late final TextEditingController _mintCtrl;
  late final TextEditingController _denomCtrl;
  late final TextEditingController _programCtrl;
  late final TextEditingController _themeCtrl;
  late final TextEditingController _varietyCtrl;
  late final TextEditingController _conditionCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _retailerCtrl;
  late final TextEditingController _invoiceCtrl;
  late final TextEditingController _storageCtrl;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _certCtrl;

  // ── Dedicated persistent FocusNodes for all fields to prevent focus detach
  // and dropped first character during rebuilds.
  late final FocusNode _yearFocus;
  late final FocusNode _mintFocus;
  late final FocusNode _denomFocus;
  late final FocusNode _programFocus;
  late final FocusNode _themeFocus;
  late final FocusNode _varietyFocus;
  late final FocusNode _conditionFocus;
  late final FocusNode _costFocus;
  late final FocusNode _qtyFocus;
  late final FocusNode _retailerFocus;
  late final FocusNode _invoiceFocus;
  late final FocusNode _storageFocus;
  late final FocusNode _notesFocus;
  late final FocusNode _certFocus;

  String _gradingService = 'None';
  Uint8List? _frontBytes;
  Uint8List? _backBytes;
  String? _frontName;
  String? _backName;

  static const _accent = Color(0xFF3B82F6);
  Color get _border => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF334155)
      : const Color(0xFFCBD5E1);
  static const _labelStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    color: Color(0xFF64748B),
    letterSpacing: 0.3,
  );

  final _formData = <String, dynamic>{'Condition': 'Ungraded'};

  @override
  void initState() {
    super.initState();
    _yearCtrl      = TextEditingController(text: _formData['Year'] as String? ?? '');
    _mintCtrl      = TextEditingController(text: _formData['Mint Mark'] as String? ?? '');
    _denomCtrl     = TextEditingController(text: _formData['Denomination'] as String? ?? '');
    _programCtrl   = TextEditingController(text: _formData['Program/Series'] as String? ?? '');
    _themeCtrl     = TextEditingController(text: _formData['Theme/Subject'] as String? ?? '');
    _varietyCtrl   = TextEditingController(text: _formData['Variety'] as String? ?? '');
    _conditionCtrl = TextEditingController(text: _formData['Condition'] as String? ?? 'Ungraded');
    _costCtrl      = TextEditingController(text: _formData['Cost'] as String? ?? '');
    _qtyCtrl       = TextEditingController(text: _formData['Quantity'] as String? ?? '');
    _retailerCtrl  = TextEditingController(text: _formData['Retailer/Website'] as String? ?? '');
    _invoiceCtrl   = TextEditingController(text: _formData['Retailer Invoice #'] as String? ?? '');
    _storageCtrl   = TextEditingController(text: _formData['Storage Location'] as String? ?? '');
    _notesCtrl     = TextEditingController(text: _formData['Notes'] as String? ?? '');
    _certCtrl      = TextEditingController(text: _formData['Cert #'] as String? ?? '');

    _yearFocus      = FocusNode();
    _mintFocus      = FocusNode();
    _denomFocus     = FocusNode();
    _programFocus   = FocusNode();
    _themeFocus     = FocusNode();
    _varietyFocus   = FocusNode();
    _conditionFocus = FocusNode();
    _costFocus      = FocusNode();
    _qtyFocus       = FocusNode();
    _retailerFocus  = FocusNode();
    _invoiceFocus   = FocusNode();
    _storageFocus   = FocusNode();
    _notesFocus     = FocusNode();
    _certFocus      = FocusNode();


    WidgetsBinding.instance.addPostFrameCallback((_) {
      WebInputHelper.applyStaticInputModes();
    });
  }

  @override
  void dispose() {
    _yearCtrl.dispose();
    _mintCtrl.dispose();
    _denomCtrl.dispose();
    _programCtrl.dispose();
    _themeCtrl.dispose();
    _varietyCtrl.dispose();
    _conditionCtrl.dispose();
    _costCtrl.dispose();
    _qtyCtrl.dispose();
    _retailerCtrl.dispose();
    _invoiceCtrl.dispose();
    _storageCtrl.dispose();
    _notesCtrl.dispose();
    _certCtrl.dispose();

    _yearFocus.dispose();
    _mintFocus.dispose();
    _denomFocus.dispose();
    _programFocus.dispose();
    _themeFocus.dispose();
    _varietyFocus.dispose();
    _conditionFocus.dispose();
    _costFocus.dispose();
    _qtyFocus.dispose();
    _retailerFocus.dispose();
    _invoiceFocus.dispose();
    _storageFocus.dispose();
    _notesFocus.dispose();
    _certFocus.dispose();

    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader('Photos', Icons.photo_camera_outlined),
          const SizedBox(height: 8),
          const Text(
            'Optional. A front or back photo can be added now or later.',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 14),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _manualPhotoSlot(front: true),
              const SizedBox(width: 12),
              _manualPhotoSlot(front: false),
            ],
          ),
          const SizedBox(height: 8),
          // ── Section: Identity ─────────────────────────────────────────────
          _sectionHeader('Identity', Icons.tag),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _buildField(
                context,
                'Year',
                'e.g. 1921',
                controller: _yearCtrl,
                focusNode: _yearFocus,  // V8.7: inputmode="numeric" on web focus
                isRequired: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: false),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (val) {
                  if (RegExp(r'^\d{4}$').hasMatch(val.trim())) {
                    _formKey.currentState?.validate();
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildMintMarkField(context),
            ),
          ]),
          const SizedBox(height: 12),
          _buildField(
            context,
            'Denomination',
            'e.g. Quarter Dollar, Dime, Cent',
            controller: _denomCtrl,
            focusNode: _denomFocus,
            isRequired: true,
            onChanged: (val) {
              if (val.trim().isNotEmpty) {
                _formKey.currentState?.validate();
              }
            },
          ),
          const SizedBox(height: 12),
          _buildField(
            context,
            'Program/Series',
            'e.g. Morgan Silver Dollar',
            controller: _programCtrl,
            focusNode: _programFocus,
            isRequired: true,
            onChanged: (val) {
              if (val.trim().isNotEmpty) {
                _formKey.currentState?.validate();
              }
            },
          ),
          _buildField(context, 'Theme/Subject', 'e.g. Liberty Head',
              controller: _themeCtrl, focusNode: _themeFocus),
          _buildField(context, 'Variety', 'e.g. Double Die, Over Mint Mark',
              controller: _varietyCtrl, focusNode: _varietyFocus),

          const SizedBox(height: 8),
          // ── Section: Condition ────────────────────────────────────────────
          _sectionHeader('Condition & Grading', Icons.grade),
          const SizedBox(height: 12),
          _buildField(context, 'Condition', 'e.g. MS65, AU58, Ungraded',
              controller: _conditionCtrl, focusNode: _conditionFocus),

          // ── Grading Service + Cert # (Fix 10) ────────────────────────────
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Grading Service',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue: _gradingService,
                  decoration: InputDecoration(
                    hintStyle: const TextStyle(color: Color(0xFFADB5BD), fontSize: 14),
                    filled: true,
                    fillColor: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: _border)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: _border)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: _accent, width: 1.5)),
                  ),
                  style: TextStyle(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white : const Color(0xFF1E293B),
                    fontSize: 16,
                  ),
                  dropdownColor: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF1E293B) : Colors.white,
                  items: ['None', 'NGC', 'PCGS', 'CAC', 'CACG', 'ANACS', 'ICG']
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (val) => setState(() => _gradingService = val ?? 'None'),
                  onSaved: (val) => _formData['Grading Service'] = val ?? 'None',
                ),
              ],
            ),
          ),
          _buildField(context, 'Cert #', 'e.g. 8321797-003',
              controller: _certCtrl, focusNode: _certFocus),

          const SizedBox(height: 8),
          // ── Section: Purchase ─────────────────────────────────────────────

          _sectionHeader('Purchase Details', Icons.receipt_long),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _buildField(
                context,
                'Cost',
                '25.00',
                controller: _costCtrl,
                focusNode: _costFocus,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                prefixText: '\$ ',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildField(
                context,
                'Quantity',
                '1',
                controller: _qtyCtrl,
                focusNode: _qtyFocus,
                keyboardType: const TextInputType.numberWithOptions(decimal: false),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
            ),
          ]),
          _buildField(context, 'Retailer/Website', 'e.g. APMEX, eBay',
              controller: _retailerCtrl, focusNode: _retailerFocus),
          _buildField(context, 'Retailer Invoice #', 'e.g. INV-9988',
              controller: _invoiceCtrl, focusNode: _invoiceFocus),

          const SizedBox(height: 8),
          // ── Section: Storage ──────────────────────────────────────────────
          _sectionHeader('Storage & Notes', Icons.inventory_2_outlined),
          const SizedBox(height: 12),
          _buildField(context, 'Storage Location', 'e.g. Safe Box A, Folder 2',
              controller: _storageCtrl, focusNode: _storageFocus),
          _buildField(context, 'Notes', 'Any additional notes',
              controller: _notesCtrl, focusNode: _notesFocus, maxLines: 3),

          const SizedBox(height: 32),

          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton.icon(
              onPressed: widget.isProcessing ? null : _submit,
              icon: widget.isProcessing
                  ? const SizedBox(
                      height: 20, width: 20,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_circle_outline, size: 20),
              label: Text(
                widget.isProcessing ? 'Saving…' : 'Save to My Collection',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 56),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      _formKey.currentState!.save();

      // Read values from controllers (controllers are the source of truth).
      final rawMint = (_mintCtrl.text.trim().toUpperCase() == 'W (WEST POINT)' || _mintCtrl.text.trim().toUpperCase() == 'W')
          ? 'W'
          : _mintCtrl.text.trim().toUpperCase();
      final yearStr = _yearCtrl.text.trim();
      final denomStr = DenominationCanon.normalize(_denomCtrl.text.trim());
      final progStr = _programCtrl.text.trim();
      final varietyStr = _varietyCtrl.text.trim();
      final resolvedMint = MintHelpers.resolveTwoFieldMint(
        rawMintMark: rawMint,
        year: yearStr,
        series: progStr,
        denomination: denomStr,
        variety: varietyStr,
      );

      final formData = <String, dynamic>{
        'Year':               yearStr,
        'mint':               resolvedMint.mint,
        'mint_mark':          resolvedMint.mintMark,
        'Mint Mark':          resolvedMint.mintMark,
        'Denomination':       denomStr,
        'Program/Series':     progStr,
        'Theme/Subject':      _themeCtrl.text.trim(),
        'Variety':            varietyStr,
        'Condition':          _conditionCtrl.text.trim(),
        'Cost':               _costCtrl.text.trim(),
        'Quantity':           _qtyCtrl.text.trim().isEmpty ? '1' : _qtyCtrl.text.trim(),
        'Retailer/Website':   _retailerCtrl.text.trim(),
        'Retailer Invoice #': _invoiceCtrl.text.trim(),
        'Storage Location':   _storageCtrl.text.trim(),
        'Notes':              _notesCtrl.text.trim(),
        // Fix 10: Grading service + cert # — same field names as scan path
        'Grading Service':    _gradingService,
        'grading_service':    _gradingService,
        'Cert #':             _certCtrl.text.trim(),
        'cert_number':        _certCtrl.text.trim(),
      };


      final normalized = CoinDataNormalizer.normalizeCoinMap(formData);
      if (_frontBytes != null) {
        normalized['_manual_front_bytes'] = _frontBytes;
        normalized['_manual_front_name'] = _frontName ?? 'front.jpg';
      }
      if (_backBytes != null) {
        normalized['_manual_back_bytes'] = _backBytes;
        normalized['_manual_back_name'] = _backName ?? 'back.jpg';
      }
      widget.onSubmit(normalized);
      _resetForm();
    }
  }

  void _resetForm() {
    _formKey.currentState?.reset();
    _yearCtrl.clear();
    _mintCtrl.clear();
    _denomCtrl.clear();
    _programCtrl.clear();
    _themeCtrl.clear();
    _varietyCtrl.clear();
    _conditionCtrl.clear();
    _costCtrl.clear();
    _qtyCtrl.text = '1';
    _retailerCtrl.clear();
    _invoiceCtrl.clear();
    _storageCtrl.clear();
    _notesCtrl.clear();
    _certCtrl.clear();
    _formData.clear();
    _frontBytes = null;
    _backBytes = null;
    _frontName = null;
    _backName = null;
    if (mounted) setState(() => _gradingService = 'None');
  }

  /// Slot tap opens the gallery in this gesture. Take Photo stays on the button.
  Future<void> _pickManualPhoto(bool front, ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 80,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        if (front) {
          _frontBytes = bytes;
          _frontName = picked.name;
        } else {
          _backBytes = bytes;
          _backName = picked.name;
        }
      });
    } catch (_) {}
  }

  Widget _manualPhotoSlot({required bool front}) {
    final bytes = front ? _frontBytes : _backBytes;
    final label = front ? 'Front' : 'Back';
    return Expanded(
      child: Column(
        children: [
          GestureDetector(
            key: Key(front ? 'manual_slot_front' : 'manual_slot_back'),
            onTap: () => _pickManualPhoto(front, ImageSource.gallery),
            child: Container(
              height: 120,
              width: double.infinity,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: bytes != null ? const Color(0xFF10B981) : const Color(0xFFCBD5E1),
                  width: bytes != null ? 3 : 2,
                ),
              ),
              child: bytes != null
                  ? Image.memory(
                      bytes,
                      key: Key(front ? 'manual_front_image' : 'manual_back_image'),
                      fit: BoxFit.contain,
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.add_a_photo_outlined, color: Color(0xFF64748B)),
                        const SizedBox(height: 6),
                        Text(label, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF334155))),
                        const Text('Optional', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                      ],
                    ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: () => _pickManualPhoto(front, ImageSource.camera),
                icon: const Icon(Icons.photo_camera, size: 16, color: Color(0xFF4C8CDA)),
                label: const Text('Take Photo', style: TextStyle(fontSize: 13, color: Color(0xFF4C8CDA))),
              ),
              TextButton.icon(
                key: Key(front ? 'manual_upload_front' : 'manual_upload_back'),
                onPressed: () => _pickManualPhoto(front, ImageSource.gallery),
                icon: const Icon(Icons.upload, size: 16, color: Color(0xFF64748B)),
                label: const Text('Upload', style: TextStyle(fontSize: 13, color: Color(0xFF64748B))),
              ),
            ],
          ),
        ],
      ),
    );
  }


  Widget _sectionHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Row(children: [
        Icon(icon, size: 16, color: const Color(0xFF94A3B8)),
        const SizedBox(width: 6),
        Text(title.toUpperCase(), style: _labelStyle),
        const SizedBox(width: 8),
        Expanded(child: Divider(color: _border)),
      ]),
    );
  }

  /// Special Mint Mark field — auto-uppercase on every keystroke.
  Widget _buildMintMarkField(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mint Mark',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: labelColor,
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: 'Mint Mark',
            textField: true,
            child: TextFormField(
              key: const ValueKey('manual_field_Mint Mark'),
              controller: _mintCtrl,
              focusNode: _mintFocus,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseTextFormatter()],
              style: TextStyle(color: isDark ? Colors.white : const Color(0xFF1E293B)),
              decoration: _inputDeco(context, 'D, S, P, W (West Point)'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(
    BuildContext context,
    String key,
    String hint, {
    TextEditingController? controller,
    bool isRequired = false,
    FocusNode? focusNode,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    String? prefixText,
    int maxLines = 1,
    ValueChanged<String>? onChanged,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RichText(
            text: TextSpan(
              text: key,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: labelColor,
              ),
              children: isRequired
                  ? const [
                      TextSpan(
                        text: ' *',
                        style: TextStyle(
                          color: Color(0xFFEF4444),
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ]
                  : null,
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: key,
            textField: true,
            child: TextFormField(
              key: ValueKey('manual_field_$key'),
              controller: controller,
              focusNode: focusNode,
              initialValue: controller == null
                  ? (_formData[key]?.toString().isNotEmpty == true ? _formData[key].toString() : null)
                  : null,
              keyboardType: keyboardType,
              inputFormatters: inputFormatters,
              maxLines: maxLines,
              style: TextStyle(color: isDark ? Colors.white : const Color(0xFF1E293B)),
              decoration: _inputDeco(context, hint, prefixText: prefixText),
              validator: isRequired ? (val) => _validatorFor(key, val) : null,
              onSaved: (val) => _formData[key] = val ?? '',
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  /// Returns the validator message for a field.
  String? _validatorFor(String key, String? val) {
    final v = val?.trim() ?? '';
    if (v.isEmpty) {
      switch (key) {
        case 'Year':
          return 'Please enter the year on the coin, like 1921.';
        case 'Denomination':
          return 'Please enter the denomination, like Quarter Dollar.';
        case 'Program/Series':
          return 'Please enter the series name, like Morgan Silver Dollar.';
        default:
          return 'This field is required.';
      }
    }
    // Year extra: must be exactly 4 digits and not in the future
    if (key == 'Year') {
      if (!RegExp(r'^\d{4}$').hasMatch(v)) {
        return 'Year must be 4 digits, like 1921.';
      }
      final year = int.tryParse(v);
      final nextYear = DateTime.now().year + 1;
      if (year != null && year > nextYear) {
        return 'That year is in the future. Please check the year on the coin.';
      }
    }
    return null;
  }

  InputDecoration _inputDeco(BuildContext context, String hint, {String? prefixText}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderCol = isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);

    return InputDecoration(
      hintText: hint,
      prefixText: prefixText,
      prefixStyle: TextStyle(color: isDark ? Colors.white : const Color(0xFF1E293B)),
      hintStyle: const TextStyle(color: Color(0xFFADB5BD), fontSize: 14),
      filled: true,
      fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: borderCol)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: borderCol)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _accent, width: 1.5)),
      errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFEF4444))),
      focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5)),
    );
  }
}

/// Forces all typed characters to uppercase immediately.
class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    return newValue.copyWith(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}

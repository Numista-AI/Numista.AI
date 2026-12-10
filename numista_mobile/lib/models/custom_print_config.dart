import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Strict allowlisted column IDs for Custom Printable Collection Inventory.
/// Never includes raw Greysheet bid/ask/GSID/cpgRetail or collector email/UID.
enum PrintColumnId {
  checkBox,
  year,
  denomination,
  themeDescription,
  mintMark,
  grade,
  quantity,
  boxLocation,
  costPaid,
  estimatedValue,
  purchaseDate,
  personalRef,
  metalContent,
  personalNotes,
}

class CustomPrintColumnSpec {
  final PrintColumnId id;
  final String label;
  final String shortHeader;
  final double minWidthPt;
  final int maxChars;
  final bool alignCenter;
  final bool isWriteIn;

  const CustomPrintColumnSpec({
    required this.id,
    required this.label,
    required this.shortHeader,
    required this.minWidthPt,
    required this.maxChars,
    this.alignCenter = false,
    this.isWriteIn = false,
  });
}

const Map<PrintColumnId, CustomPrintColumnSpec> kPrintColumnSpecs = {
  PrintColumnId.checkBox: CustomPrintColumnSpec(
    id: PrintColumnId.checkBox,
    label: '[ ] Check-Off Box (Write-In)',
    shortHeader: '[ ]',
    minWidthPt: 28,
    maxChars: 4,
    alignCenter: true,
    isWriteIn: true,
  ),
  PrintColumnId.year: CustomPrintColumnSpec(
    id: PrintColumnId.year,
    label: 'Year',
    shortHeader: 'Year',
    minWidthPt: 46,
    maxChars: 16,
    alignCenter: true,
  ),
  PrintColumnId.denomination: CustomPrintColumnSpec(
    id: PrintColumnId.denomination,
    label: 'Denomination',
    shortHeader: 'Denomination',
    minWidthPt: 78,
    maxChars: 24,
  ),
  PrintColumnId.themeDescription: CustomPrintColumnSpec(
    id: PrintColumnId.themeDescription,
    label: 'Theme & Description',
    shortHeader: 'Theme & Description',
    minWidthPt: 170,
    maxChars: 160,
  ),
  PrintColumnId.mintMark: CustomPrintColumnSpec(
    id: PrintColumnId.mintMark,
    label: 'Mint Mark (MM)',
    shortHeader: 'MM',
    minWidthPt: 34,
    maxChars: 8,
    alignCenter: true,
  ),
  PrintColumnId.grade: CustomPrintColumnSpec(
    id: PrintColumnId.grade,
    label: 'Grade / Condition',
    shortHeader: 'Grade',
    minWidthPt: 88,
    maxChars: 40,
  ),
  PrintColumnId.quantity: CustomPrintColumnSpec(
    id: PrintColumnId.quantity,
    label: 'Quantity (Qty)',
    shortHeader: 'Qty',
    minWidthPt: 32,
    maxChars: 8,
    alignCenter: true,
  ),
  PrintColumnId.boxLocation: CustomPrintColumnSpec(
    id: PrintColumnId.boxLocation,
    label: 'Box / Location (Pre-filled or Blank)',
    shortHeader: 'Box / Loc',
    minWidthPt: 86,
    maxChars: 36,
    isWriteIn: true,
  ),
  PrintColumnId.costPaid: CustomPrintColumnSpec(
    id: PrintColumnId.costPaid,
    label: 'Cost Paid',
    shortHeader: 'Cost',
    minWidthPt: 58,
    maxChars: 18,
    alignCenter: true,
  ),
  PrintColumnId.estimatedValue: CustomPrintColumnSpec(
    id: PrintColumnId.estimatedValue,
    label: 'Estimated Value',
    shortHeader: 'Est. Value',
    minWidthPt: 66,
    maxChars: 20,
    alignCenter: true,
  ),
  PrintColumnId.purchaseDate: CustomPrintColumnSpec(
    id: PrintColumnId.purchaseDate,
    label: 'Purchase Date',
    shortHeader: 'Purchased',
    minWidthPt: 66,
    maxChars: 16,
    alignCenter: true,
  ),
  PrintColumnId.personalRef: CustomPrintColumnSpec(
    id: PrintColumnId.personalRef,
    label: 'Personal Ref #',
    shortHeader: 'Ref #',
    minWidthPt: 52,
    maxChars: 20,
    alignCenter: true,
  ),
  PrintColumnId.metalContent: CustomPrintColumnSpec(
    id: PrintColumnId.metalContent,
    label: 'Metal Content',
    shortHeader: 'Metal',
    minWidthPt: 62,
    maxChars: 24,
  ),
  PrintColumnId.personalNotes: CustomPrintColumnSpec(
    id: PrintColumnId.personalNotes,
    label: 'Personal Notes',
    shortHeader: 'Notes',
    minWidthPt: 110,
    maxChars: 120,
  ),
};

enum CustomPrintPreset {
  physicalCountChecklist,
  cleanReferenceCopy,
  storageContainerIndex,
  costValueSummary,
  custom,
}

enum PrintCollectionScope { coins, currency, both }

enum PrintGroupingMode {
  denomination,
  year,
  programSeries,
  boxLocation,
  alphabetical,
}

enum PrintOrientation { landscape, portrait }

enum PrintDensity { largePrint60Plus11pt, compact9pt }

class CustomPrintConfig {
  static const String prefsKey = 'custom_print_inventory_config_v1';

  final CustomPrintPreset preset;
  final List<PrintColumnId> selectedColumns;
  final PrintCollectionScope scope;
  final PrintGroupingMode grouping;
  final PrintOrientation orientation;
  final PrintDensity density;
  final bool includeCoverToc;
  final bool includeSoldItems;

  const CustomPrintConfig({
    this.preset = CustomPrintPreset.physicalCountChecklist,
    this.selectedColumns = const [
      PrintColumnId.checkBox,
      PrintColumnId.year,
      PrintColumnId.denomination,
      PrintColumnId.themeDescription,
      PrintColumnId.mintMark,
      PrintColumnId.grade,
      PrintColumnId.quantity,
      PrintColumnId.boxLocation,
    ],
    this.scope = PrintCollectionScope.both,
    this.grouping = PrintGroupingMode.denomination,
    this.orientation = PrintOrientation.landscape,
    this.density = PrintDensity.largePrint60Plus11pt,
    this.includeCoverToc = true,
    this.includeSoldItems = false,
  });

  static List<PrintColumnId> columnsForPreset(CustomPrintPreset preset) {
    switch (preset) {
      case CustomPrintPreset.physicalCountChecklist:
        return const [
          PrintColumnId.checkBox,
          PrintColumnId.year,
          PrintColumnId.denomination,
          PrintColumnId.themeDescription,
          PrintColumnId.mintMark,
          PrintColumnId.grade,
          PrintColumnId.quantity,
          PrintColumnId.boxLocation,
        ];
      case CustomPrintPreset.cleanReferenceCopy:
        return const [
          PrintColumnId.year,
          PrintColumnId.denomination,
          PrintColumnId.themeDescription,
          PrintColumnId.mintMark,
          PrintColumnId.grade,
          PrintColumnId.quantity,
        ];
      case CustomPrintPreset.storageContainerIndex:
        return const [
          PrintColumnId.checkBox,
          PrintColumnId.boxLocation,
          PrintColumnId.year,
          PrintColumnId.denomination,
          PrintColumnId.themeDescription,
          PrintColumnId.mintMark,
          PrintColumnId.quantity,
        ];
      case CustomPrintPreset.costValueSummary:
        return const [
          PrintColumnId.year,
          PrintColumnId.denomination,
          PrintColumnId.themeDescription,
          PrintColumnId.mintMark,
          PrintColumnId.grade,
          PrintColumnId.quantity,
          PrintColumnId.costPaid,
          PrintColumnId.estimatedValue,
        ];
      case CustomPrintPreset.custom:
        return columnsForPreset(CustomPrintPreset.physicalCountChecklist);
    }
  }

  double get usablePageWidthPt =>
      orientation == PrintOrientation.landscape ? 720.0 : 540.0;

  double get totalMinColumnWidthPt => selectedColumns.fold<double>(
        0.0,
        (sum, id) => sum + (kPrintColumnSpecs[id]?.minWidthPt ?? 60.0),
      );

  bool get exceedsPortraitLargePrintBudget =>
      orientation == PrintOrientation.portrait &&
      density == PrintDensity.largePrint60Plus11pt &&
      totalMinColumnWidthPt > usablePageWidthPt;

  CustomPrintConfig copyWith({
    CustomPrintPreset? preset,
    List<PrintColumnId>? selectedColumns,
    PrintCollectionScope? scope,
    PrintGroupingMode? grouping,
    PrintOrientation? orientation,
    PrintDensity? density,
    bool? includeCoverToc,
    bool? includeSoldItems,
  }) {
    final cols = selectedColumns ?? this.selectedColumns;
    return CustomPrintConfig(
      preset: preset ?? this.preset,
      selectedColumns: List<PrintColumnId>.unmodifiable(
        cols.isEmpty ? columnsForPreset(CustomPrintPreset.physicalCountChecklist) : cols,
      ),
      scope: scope ?? this.scope,
      grouping: grouping ?? this.grouping,
      orientation: orientation ?? this.orientation,
      density: density ?? this.density,
      includeCoverToc: includeCoverToc ?? this.includeCoverToc,
      includeSoldItems: includeSoldItems ?? this.includeSoldItems,
    );
  }

  Map<String, dynamic> toJson() => {
        'preset': preset.name,
        'selectedColumns': selectedColumns.map((c) => c.name).toList(),
        'scope': scope.name,
        'grouping': grouping.name,
        'orientation': orientation.name,
        'density': density.name,
        'includeCoverToc': includeCoverToc,
        'includeSoldItems': includeSoldItems,
      };

  factory CustomPrintConfig.fromJson(Map<String, dynamic> json) {
    T enumByName<T extends Enum>(List<T> values, dynamic raw, T fallback) {
      final s = raw?.toString() ?? '';
      for (final v in values) {
        if (v.name == s) return v;
      }
      return fallback;
    }

    final rawCols = json['selectedColumns'];
    final cols = <PrintColumnId>[];
    if (rawCols is List) {
      for (final item in rawCols) {
        final match = PrintColumnId.values
            .where((e) => e.name == item?.toString())
            .toList();
        if (match.isNotEmpty && !cols.contains(match.first)) {
          cols.add(match.first);
        }
      }
    }
    return CustomPrintConfig(
      preset: enumByName(
        CustomPrintPreset.values,
        json['preset'],
        CustomPrintPreset.physicalCountChecklist,
      ),
      selectedColumns: cols.isEmpty
          ? columnsForPreset(CustomPrintPreset.physicalCountChecklist)
          : List<PrintColumnId>.unmodifiable(cols),
      scope: enumByName(
        PrintCollectionScope.values,
        json['scope'],
        PrintCollectionScope.both,
      ),
      grouping: enumByName(
        PrintGroupingMode.values,
        json['grouping'],
        PrintGroupingMode.denomination,
      ),
      orientation: enumByName(
        PrintOrientation.values,
        json['orientation'],
        PrintOrientation.landscape,
      ),
      density: enumByName(
        PrintDensity.values,
        json['density'],
        PrintDensity.largePrint60Plus11pt,
      ),
      includeCoverToc: json['includeCoverToc'] is bool
          ? json['includeCoverToc'] as bool
          : true,
      includeSoldItems: json['includeSoldItems'] is bool
          ? json['includeSoldItems'] as bool
          : false,
    );
  }

  static Future<CustomPrintConfig> loadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.trim().isEmpty) {
        return const CustomPrintConfig();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return CustomPrintConfig.fromJson(decoded);
      }
    } catch (_) {}
    return const CustomPrintConfig();
  }

  static Future<void> saveToPrefs(CustomPrintConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(config.toJson()));
  }
}

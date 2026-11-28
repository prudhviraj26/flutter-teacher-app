import 'package:intl/intl.dart';

/// Shared date formatting helper ensuring consistent dd-MMM-yyyy (e.g. 28-Nov-2026)
/// English display across all modules while leaving internal ISO/API keys untouched.
class DateFormatter {
  static final DateFormat _displayFormat = DateFormat('dd-MMM-yyyy', 'en_US');
  static final DateFormat _weekdayFormat = DateFormat('EEEE', 'en_US');

  /// Parses [DateTime] or common date string formats into local [DateTime].
  static DateTime? tryParseFlexible(dynamic input) {
    if (input == null) return null;
    if (input is DateTime) return input.toLocal();

    final raw = input.toString().trim();
    if (raw.isEmpty) return null;

    DateTime? parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(raw);
      if (dmy != null) {
        final d = int.tryParse(dmy.group(1)!);
        final m = int.tryParse(dmy.group(2)!);
        final y = int.tryParse(dmy.group(3)!);
        if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
          parsed = DateTime(y, m, d);
        }
      }
    }
    if (parsed == null) {
      for (final fmt in const ['EEEE, d MMMM yyyy', 'd MMMM yyyy', 'd MMM yyyy', 'MMM d, yyyy', 'MMMM d, yyyy']) {
        try {
          parsed = DateFormat(fmt, 'en_US').parseLoose(raw);
          break;
        } catch (_) {}
      }
    }
    return parsed?.toLocal();
  }

  /// Formats [input] as dd-MMM-yyyy in English (e.g. 28-Nov-2026).
  static String formatDisplayDate(dynamic input, {String fallback = ''}) {
    if (input == null) return fallback;
    final parsed = tryParseFlexible(input);
    if (parsed != null) return _displayFormat.format(parsed);
    final raw = input.toString().trim();
    return raw.isNotEmpty ? raw : fallback;
  }

  /// Formats [input] with weekday prefix (e.g. Saturday, 28-Nov-2026).
  static String formatWithWeekday(dynamic input, {String fallback = ''}) {
    final parsed = tryParseFlexible(input);
    if (parsed != null) {
      return '${_weekdayFormat.format(parsed)}, ${_displayFormat.format(parsed)}';
    }
    return formatDisplayDate(input, fallback: fallback);
  }
}


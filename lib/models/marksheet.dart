String _summary(Map<String, dynamic>? data) {
  if (data == null) return '';
  final percent = data['percentage'] as num?;
  return [
    if (percent != null) '${percent.toStringAsFixed(2)}%',
    if (data['grade'] != null) data['grade'],
    if (data['status'] != null) data['status'],
    if ((data['remark'] ?? '').isNotEmpty) data['remark'],
  ].join(' / ');
}

class SubjectResult {
  final String name;
  final String value, summary;
  final bool failed;
  final int? maximum;
  final int? passMark;

  SubjectResult.fromJson(Map<String, dynamic> data)
      : name = data['name'],
        value = data['value'],
        failed = data['status'] == 'Fail',
        summary = [
          if (_summary(data).isNotEmpty) _summary(data),
          for (final part in (data['components'] as List?) ?? [])
            "${part['name']}  ${part['value']} / ${part['maximum']}",
        ].join('\n'),
        maximum = data['maximum'],
        passMark = data['passMark'];

  bool get absent => value == 'Absent';
  bool get belowPass =>
      maximum != null &&
      !absent &&
      passMark != null &&
      double.parse(value) < passMark!;
}

class Marksheet {
  final String id, name, year, section, summary;
  final DateTime publishedAt;
  final DateTime? revisedAt;
  final List<SubjectResult> subjects;
  Marksheet.fromJson(Map<String, dynamic> data)
      : id = data['id'],
        name = data['name'],
        year = data['year'],
        summary = _summary(data['overall']),
        section = "${data['className']} · ${data['section']}",
        publishedAt = DateTime.parse(data['publishedAt']),
        revisedAt = DateTime.tryParse(data['revisedAt'] ?? ''),
        subjects = (data['subjects'] as List)
            .cast<Map<String, dynamic>>()
            .map(SubjectResult.fromJson)
            .toList();

  // Match the admin review. Grades are never converted to marks and absence is not a zero.
  String? get total {
    final marks = subjects.where((m) => m.maximum != null);
    if (marks.isEmpty || marks.any((m) => m.absent)) return null;
    final earned = marks.fold<int>(
      0,
      (sum, m) => sum + (double.parse(m.value) * 100).round(),
    );
    final maximum = marks.fold<int>(0, (sum, m) => sum + m.maximum!);
    final formatted = earned % 100 == 0
        ? (earned ~/ 100).toString()
        : (earned / 100).toString();
    return '$formatted / $maximum';
  }
}

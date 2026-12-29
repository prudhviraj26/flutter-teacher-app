import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/models.dart';

/// One authorized roll per section. No contacts, health data or submission queue.
class AttendanceDraftStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static Future<void> _writes = Future.value();
  static Future<void> get settled => _writes;

  // Serialize updates across sign-out and sign-in as well as rapid taps.
  static Future<void> _enqueue(Future<void> Function() action) {
    final result = _writes.then((_) => action());
    _writes = result.catchError((Object _) {});
    return result;
  }

  static String today() => DateTime.now()
      .toUtc()
      .add(const Duration(hours: 5, minutes: 30))
      .toIso8601String()
      .split('T')
      .first;

  final String owner;
  final String year;
  final String date;
  AttendanceDraftStore(this.owner, this.year, this.date);
  String get _prefix => 'attendance_roll_${owner}_';
  String _key(String section) => '$_prefix$section';

  Future<void> remove(String section) =>
      _enqueue(() => _storage.delete(key: _key(section)));

  Future<void> save(String section, List<Student> students,
      Map<String, String> marks, Map<String, String> reasons, bool edited) {
    final value = jsonEncode({
      'year': year,
      'day': date,
      'section': section,
      'edited': edited,
      'students': [
        for (final s in students)
          {
            'id': s.id,
            'name': s.name,
            'roll': s.rollNo,
            'class': s.studentClass,
            'status': marks[s.id] ?? 'P',
            if (marks[s.id] == 'A') 'reason': reasons[s.id] ?? '',
          }
      ]
    });
    return _enqueue(() => _storage.write(key: _key(section), value: value));
  }

  Future<Map<String, AttendanceRoll>> restore(Set<String> assigned) async {
    await settled;
    final result = <String, AttendanceRoll>{};
    final stored = await _storage.readAll();
    for (final entry
        in stored.entries.where((e) => e.key.startsWith(_prefix)).toList()) {
      final section = entry.key.substring(_prefix.length);
      final data = jsonDecode(entry.value) as Map<String, dynamic>;
      if (!assigned.contains(section) ||
          data['year'] != year ||
          data['day'] != date ||
          data['section'] != section) {
        await remove(section);
        continue;
      }
      final roll = AttendanceRoll(data['edited'] == true);
      for (final row in data['students'] as List) {
        final id = row['id'] as String;
        roll.students.add(Student(
            id: id,
            name: row['name'],
            rollNo: row['roll'],
            studentClass: row['class'],
            sectionId: section,
            enrollmentNo: '',
            dateOfBirth: '',
            gender: '',
            parentName: '',
            parentMobile: '',
            address: '',
            bloodGroup: '',
            emergencyContact: ''));
        roll.marks[id] = row['status'];
        if (row['status'] == 'A') roll.reasons[id] = row['reason'] ?? '';
      }
      if (roll.students.isNotEmpty) result[section] = roll;
    }
    return result;
  }
}

class AttendanceRoll {
  final bool edited;
  final students = <Student>[];
  final marks = <String, String>{};
  final reasons = <String, String>{};
  AttendanceRoll(this.edited);
}

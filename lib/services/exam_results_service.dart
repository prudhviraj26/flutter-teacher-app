import '../models/marksheet.dart';
import 'api_service.dart';
import 'examinations_service.dart' show Json, StudentMark;

class ResultStudent {
  final String id, name, sectionId, section;
  final int? roll;
  ResultStudent(Json row, this.sectionId, this.section)
      : id = row['id'],
        name = StudentMark.fullName(row['student']),
        roll = row['rollNumber'];
}

class ResultRoster {
  final String? yearId, year;
  final sections = <String, String>{};
  final students = <ResultStudent>[];
  ResultRoster(Json data)
      : yearId = data['year']?['id'],
        year = data['year']?['name'] {
    if (yearId == null) return;
    for (final section in (data['sections'] as List).cast<Json>()) {
      final String id = section['id'];
      final label = "${section['class']['name']} ${section['name']}".trim();
      sections[id] = label;
      for (final row in (section['enrollments'] as List).cast<Json>()) {
        students.add(ResultStudent(row, id, label));
      }
    }
  }
}

class ExamResultsService {
  const ExamResultsService();
  static const path = '/examinations/results/students';
  Future<ResultRoster> roster() async =>
      ResultRoster(await ApiService.get(path));
  // A changed year or section invalidates the roster from which the student was opened.
  Future<List<Marksheet>?> results(ResultStudent student, String yearId) async {
    final data = await ApiService.get('$path/${student.id}') as Json;
    if (data['yearId'] != yearId || data['sectionId'] != student.sectionId) {
      return null;
    }
    return (data['results'] as List)
        .cast<Json>()
        .map(Marksheet.fromJson)
        .toList();
  }
}

import 'api_service.dart';

typedef Json = Map<String, dynamic>;

class ExamSummary {
  final String id, name, section, status;
  final String? feedback;
  final int total, pending, revision, correctionCount;
  ExamSummary(Json json)
      : id = json['id'],
        name = json['name'],
        section =
            "${json['section']['class']['name']} · ${json['section']['name']}",
        status = json['status'],
        feedback = json['feedback'],
        revision = json['revision'],
        correctionCount = json['correctionCount'] ?? 0,
        total = json['total'] ?? 0,
        pending = json['pending'] ?? 0;
}

class ExamDetail extends ExamSummary {
  final List<ExamPaper> papers;
  final bool canSubmit, canSubmitCorrection;
  final List<Json> corrections;
  ExamDetail(super.json)
      : corrections = ((json['corrections'] as List?) ?? []).cast<Json>(),
        papers =
            (json['papers'] as List).cast<Json>().map(ExamPaper.new).toList(),
        canSubmitCorrection = json['canSubmitCorrection'] == true,
        canSubmit = json['canSubmit'] == true && json['status'] == 'open';
  int get missing => papers.fold(0, (sum, p) => sum + p.missing);
  bool get ready =>
      canSubmit && missing == 0 && papers.any((p) => p.marks.isNotEmpty);
}

class ExamPaper {
  final String id, name;
  final int? maximum;
  final List<String> grades;
  final bool canEdit;
  final List<StudentMark> marks;
  ExamPaper(Json json)
      : id = json['id'],
        name = json['name'],
        maximum = json['maximum'],
        grades = List<String>.from(json['grades']),
        canEdit = json['canEdit'] == true,
        marks =
            (json['marks'] as List).cast<Json>().map(StudentMark.new).toList();
  int get missing => marks.where((m) => m.value.isEmpty).length;
  bool accepts(String value) {
    if (value.isEmpty || value == 'Absent') return true;
    if (maximum == null) return grades.contains(value);
    return RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(value) &&
        double.parse(value) <= maximum!;
  }
}

class StudentMark {
  final String id, name, value;
  final int? roll;
  StudentMark(Json json)
      : id = json['enrollmentId'],
        value = json['value'] ?? '',
        roll = json['enrollment']['rollNumber'],
        name = fullName(json['enrollment']['student']);
  static String fullName(Json student) =>
      ['firstName', 'middleName', 'lastName']
          .map((key) => student[key])
          .whereType<String>()
          .where((part) => part.isNotEmpty)
          .join(' ');
}

class ExamUnavailable implements Exception {}

class ExaminationsService {
  const ExaminationsService();
  Future<({String? year, List<ExamSummary> exams, List<Json> timetables})> loadCurrent() async {
    final data = await ApiService.get('/examinations/current') as Json;
    return (
      year: data['year'] as String?,
      timetables: ((data['timetables'] as List?) ?? []).cast<Json>(),
      exams: (data['exams'] as List).cast<Json>().map(ExamSummary.new).toList()
    );
  }

  Future<ExamDetail> detail(String id) async {
    try {
      return ExamDetail(await ApiService.get('/examinations/current/$id'));
    } on ApiResponseException catch (error) {
      if (error.statusCode == 403 || error.statusCode == 404) {
        throw ExamUnavailable();
      }
      rethrow;
    }
  }

  Future<void> submitCorrection(ExamDetail exam, String id, String value) async {
    await ApiService.post('/examinations/${exam.id}/corrections', {
      'revision': exam.revision,
      'action': 'submit',
      'items': [{'id': id, 'value': value}]
    });
  }

  Future<void> submit(ExamDetail exam) async {
    await ApiService.post('/examinations/${exam.id}/action',
        {'revision': exam.revision, 'action': 'submit'});
  }

  Future<void> save(
      ExamDetail exam, ExamPaper paper, Map<String, String> edits) async {
    await ApiService.put('/examinations/${exam.id}/papers/${paper.id}', {
      'revision': exam.revision,
      'entries': [
        for (final e in edits.entries) {'enrollmentId': e.key, 'value': e.value}
      ]
    });
  }
}

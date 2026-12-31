import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../state/app_state.dart';
import '../constants/colors.dart';
import '../models/models.dart';
import '../utils/date_formatter.dart';
import '../widgets/student_directory_header.dart';
import 'attendance_screens.dart';

enum RosterAttendance {
  present('Present Today', Color(0xFFE0F2F1), Color(0xFF00796B)),
  absent('Absent Today', Color(0xFFFFEBEE), Color(0xFFC62828)),
  late('Late Today', Color(0xFFFEF3C7), Color(0xFFD97706)),
  halfDay('Half Day', Color(0xFFFEF3C7), Color(0xFFD97706)),
  holiday('School Holiday', Color(0xFFE0F2F1), Color(0xFF00796B)),
  closed('No attendance', Color(0xFFE0F2F1), Color(0xFF00796B)),
  pending('Not marked', Color(0xFFFEF3C7), Color(0xFFD97706));

  const RosterAttendance(this.label, this.background, this.foreground);
  final String label;
  final Color background, foreground;

  static RosterAttendance fromStatus(String? status) => switch (status) {
        'present' => present,
        'absent' => absent,
        'late' => late,
        'half_day' => halfDay,
        'school_holiday' => holiday,
        'closed' => closed,
        _ => pending,
      };
}

class StudentRosterScreen extends StatefulWidget {
  const StudentRosterScreen({super.key});

  @override
  State<StudentRosterScreen> createState() => _StudentRosterScreenState();
}

class _StudentRosterScreenState extends State<StudentRosterScreen> {
  String _searchQuery = '';
  String _activeFilter = 'all'; // 'all' | 'absent' | 'attendance'
  String _selectedClass = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final appState = Provider.of<AppState>(context, listen: false);
      appState.refreshRoster();
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final scope = DirectoryScope(appState, _selectedClass);
    final tr = appState.translate;
    final query = _searchQuery.trim().toLowerCase();
    final token = Teacher.normalizeClassToken(query);
    final matching = scope.students
        .where((s) =>
            query.isEmpty ||
            s.name.toLowerCase().contains(query) ||
            s.rollNo.toLowerCase().contains(query) ||
            s.enrollmentNo.toLowerCase().contains(query) ||
            s.parentName.toLowerCase().contains(query) ||
            s.parentMobile.contains(query) ||
            s.studentClass.toLowerCase().contains(query) ||
            (token.isNotEmpty &&
                Teacher.normalizeClassToken(s.studentClass).contains(token)))
        .toList();
    final absent =
        matching.where((s) => appState.recordedToday(s) == 'absent').toList();
    final low = matching.where((s) => s.hasLowAttendance).toList();
    final filteredStudents = switch (_activeFilter) {
      'absent' => absent,
      'attendance' => low,
      _ => matching,
    };
    final pending = _activeFilter == 'absent' &&
        matching.any((s) => appState.recordedToday(s) == null);
    final section = scope.selected.isEmpty
        ? null
        : appState.teacher?.resolveSectionId(scope.selected);
    final closed = matching.isNotEmpty && matching.every((student) =>
        const {'closed', 'school_holiday'}.contains(appState.recordedToday(student)));
    final canMark = pending &&
        section != null &&
        section.isNotEmpty &&
        (appState.teacher?.allClassTeacherSectionIds.contains(section) ??
            false) &&
        !appState.isAttendanceSubmittedForSection(section);
    final emptyMessage = closed && _activeFilter == 'absent'
        ? RosterAttendance.closed.label
        : query.isNotEmpty
        ? tr('directoryNoMatches')
        : scope.students.isEmpty
            ? tr('directoryEmpty')
            : pending
                ? tr('directoryPending')
                : _activeFilter == 'absent'
                    ? tr('directoryNoAbsences')
                    : tr('directoryNoLow');

    return Scaffold(
      body: Column(
        children: [
          StudentDirectoryHeader(
            title: tr('students'),
            color: AppColors.secondary,
            scope: scope,
            count: matching.length,
            onClassChanged: (value) => setState(() => _selectedClass = value),
            onSearch: (value) => setState(() => _searchQuery = value),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(children: [
              _buildFilterChip(
                  tr('all'), 'all', matching.length, AppColors.secondary),
              const SizedBox(width: 8),
              _buildFilterChip(tr('absentToday'), 'absent', absent.length,
                  const Color(0xFFE11D48)),
              const SizedBox(width: 8),
              _buildFilterChip(tr('directoryLow'), 'attendance', low.length,
                  const Color(0xFFC62828)),
            ]),
          ),
          if (pending && absent.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(tr('directoryPending'),
                  style: const TextStyle(fontSize: 12)),
            ),
          StudentDirectoryList(
            color: AppColors.secondary,
            count: filteredStudents.length,
            emptyMessage: emptyMessage,
            emptyAction: !canMark || query.isNotEmpty
                ? null
                : ElevatedButton.icon(
                    onPressed: () async {
                      appState.setActiveAttendanceSection(section,
                          className: scope.selected);
                      await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  const AttendanceRollCallScreen()));
                      if (mounted) appState.refreshRoster();
                    },
                    icon: const Icon(Icons.how_to_reg),
                    label: Text(tr('markAttendance')),
                  ),
            itemBuilder: (context, index) {
              final s = filteredStudents[index];
              final badge =
                  RosterAttendance.fromStatus(appState.recordedToday(s));
              final isLowAttn = s.hasLowAttendance;

              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x0A000000),
                          blurRadius: 4,
                          offset: Offset(0, 2))
                    ],
                  ),
                  child: InkWell(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) =>
                              StudentProfileScreen(studentId: s.id),
                        ),
                      );
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          // Roll / Initials Avatar
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: (badge == RosterAttendance.absent)
                                  ? const Color(0xFFFFEBEE)
                                  : AppColors.secondary.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              s.name.isNotEmpty ? s.name[0].toUpperCase() : 'S',
                              style: TextStyle(
                                color: badge == RosterAttendance.absent
                                    ? const Color(0xFFC62828)
                                    : AppColors.secondary,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),

                          // Student Info
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        s.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: Color(0xFF1F2937),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    // Attendance percentage chip
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isLowAttn
                                            ? const Color(0xFFFFEBEE)
                                            : const Color(0xFFE0F2F1),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        s.attendanceLabel,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: isLowAttn
                                              ? const Color(0xFFC62828)
                                              : const Color(0xFF00796B),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${s.studentClass} • GR: ${s.enrollmentNo}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey,
                                      fontWeight: FontWeight.w500),
                                ),
                                const SizedBox(height: 6),

                                // Status tags row
                                Row(
                                  children: [
                                    _buildStatusBadge(badge.label,
                                        badge.background, badge.foreground),
                                    const SizedBox(width: 6),
                                    if (s.parentName.isNotEmpty)
                                      Expanded(
                                        child: Text(
                                          'Parent: ${s.parentName}',
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.grey.shade600),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.chevron_right,
                              color: Colors.grey, size: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(
      String label, String value, int count, Color activeColor) {
    final bool isSelected = _activeFilter == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeFilter = value),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? activeColor : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: isSelected ? activeColor : const Color(0xFFE5E7EB)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? Colors.white : Colors.grey.shade700,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: isSelected ? Colors.white24 : Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: isSelected ? Colors.white : Colors.grey.shade700,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String text, Color bg, Color textC) {
    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
            color: textC,
            fontSize: 8,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5),
      ),
    );
  }
}

class StudentProfileScreen extends StatelessWidget {
  final String studentId;

  const StudentProfileScreen({
    super.key,
    required this.studentId,
  });

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final s = appState.students.firstWhere(
      (student) => student.id == studentId,
      orElse: () => Student(id: '', name: 'Unknown', rollNo: '', enrollmentNo: '', studentClass: '', dateOfBirth: '', gender: '', parentName: '', parentMobile: '', address: '', bloodGroup: '', emergencyContact: ''),
    );

    final badge = RosterAttendance.fromStatus(appState.recordedToday(s));
    if (s.id.isEmpty) {
      return Scaffold(
        body: Center(
          child: Text(appState.translate('studentNotFound')),
        ),
      );
    }

    return Scaffold(
      body: Column(
        children: [
          // Header & Student Banner
          Container(
            color: AppColors.secondary,
            padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
            child: Column(
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.arrow_back, color: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      appState.translate('studentProfile'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Student Profile Card
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: AppColors.secondary,
                        foregroundColor: Colors.white,
                        child: Text(
                          s.name.isNotEmpty ? s.name[0] : '?',
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1F2937),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${s.studentClass}${s.enrollmentNo.isNotEmpty ? ' • GR: ${s.enrollmentNo}' : ''}',
                              style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w500),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: badge.background,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    badge.label.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: badge.foreground,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: s.hasLowAttendance ? const Color(0xFFFFEBEE) : const Color(0xFFE0F2F1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${s.attendanceLabel} Overall',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: s.hasLowAttendance ? const Color(0xFFC62828) : const Color(0xFF00796B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Details List
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              children: [
                // Academic Info Card
                _buildSectionCard(
                  icon: Icons.school_outlined,
                  title: 'Academic Details',
                  items: [
                    {'label': 'Class & Section', 'value': s.studentClass},
                    {'label': appState.translate('enrollmentNo'), 'value': s.enrollmentNo},
                    {'label': 'Roll Number', 'value': s.rollNo.isNotEmpty ? s.rollNo : 'Not Assigned'},
                    {'label': 'Attendance Rate', 'value': s.attendanceLabel},
                  ],
                ),
                const SizedBox(height: 16),

                // Personal Info Card
                _buildSectionCard(
                  icon: Icons.person_outline,
                  title: appState.translate('studentDetails'),
                  items: [
                    {'label': appState.translate('dateOfBirth'), 'value': _formatDob(s.dateOfBirth)},
                    {'label': appState.translate('gender'), 'value': s.gender},
                    {'label': appState.translate('bloodGroup'), 'value': s.bloodGroup.isNotEmpty ? s.bloodGroup : 'Not Specified'},
                  ],
                ),
                const SizedBox(height: 16),

                // Parent / Guardian Card with Call & Message actions
                _buildParentSectionCard(context, s),
                const SizedBox(height: 16),

                // Address Card
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: const [
                      BoxShadow(color: Color(0x05000000), blurRadius: 4, offset: Offset(0, 2))
                    ],
                  ),
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.map_outlined, color: AppColors.secondary),
                          const SizedBox(width: 8),
                          Text(
                            appState.translate('address'),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F2937)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        s.address.isNotEmpty ? s.address : 'Address not provided',
                        style: const TextStyle(fontSize: 13, color: Color(0xFF374151), height: 1.5, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _makePhoneCall(String phoneNumber) async {
    final clean = phoneNumber.replaceAll(RegExp(r'[^\d+]'), '');
    if (clean.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: clean);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (e) {
      debugPrint('Error launching dialer: $e');
    }
  }

  Widget _buildParentSectionCard(BuildContext context, Student s) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Color(0x05000000), blurRadius: 4, offset: Offset(0, 2))
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.family_restroom_outlined, color: AppColors.secondary),
                  SizedBox(width: 8),
                  Text(
                    'Parent & Guardian',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F2937)),
                  ),
                ],
              ),
              if (s.parentMobile.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.call, color: AppColors.secondary, size: 20),
                  tooltip: 'Call Parent',
                  onPressed: () => _makePhoneCall(s.parentMobile),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _buildInfoRow('Parent Name', s.parentName),
          const SizedBox(height: 8),
          _buildPhoneRow('Primary Mobile', s.parentMobile),
          if (s.emergencyContact.isNotEmpty && s.emergencyContact != s.parentMobile) ...[
            const SizedBox(height: 8),
            _buildPhoneRow('Emergency Contact', s.emergencyContact),
          ],
        ],
      ),
    );
  }

  Widget _buildPhoneRow(String label, String value) {
    final clean = value.replaceAll(RegExp(r'[^\d+]'), '');
    return InkWell(
      onTap: clean.isNotEmpty ? () => _makePhoneCall(value) : null,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.grey, fontSize: 13)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (clean.isNotEmpty) ...[
                  const Icon(Icons.call_outlined, color: AppColors.secondary, size: 14),
                  const SizedBox(width: 4),
                ],
                Text(
                  value.isNotEmpty ? value : 'N/A',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: clean.isNotEmpty ? AppColors.secondary : const Color(0xFF374151),
                    fontSize: 13,
                    decoration: clean.isNotEmpty ? TextDecoration.underline : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.grey, fontSize: 13)),
        Text(
          value.isNotEmpty ? value : 'N/A',
          style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF374151), fontSize: 13),
        ),
      ],
    );
  }

  String _formatDob(String rawDob) {
    if (rawDob.isEmpty) return 'Not Provided';
    try {
      final dt = DateTime.parse(rawDob.split('T')[0]);
      final now = DateTime.now();
      var age = now.year - dt.year;
      if (now.month < dt.month || (now.month == dt.month && now.day < dt.day)) {
        age--;
      }
      return '${DateFormatter.formatDisplayDate(dt)} ($age yrs)';
    } catch (_) {
      return rawDob;
    }
  }

  Widget _buildSectionCard({
    required IconData icon,
    required String title,
    required List<Map<String, dynamic>> items,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Color(0x05000000), blurRadius: 4, offset: Offset(0, 2))
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.secondary),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F2937)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Column(
            children: items.map((item) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${item['label']}:',
                      style: const TextStyle(color: Colors.grey, fontSize: 13),
                    ),
                    Text(
                      item['value'] != null && item['value'].toString().isNotEmpty ? item['value'].toString() : 'N/A',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF374151),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'class_selector_dropdown.dart';

/// Restrict "All" to the same sections offered by the class menu.
class DirectoryScope {
  final List<String> classes;
  final String selected;
  final List<Student> students;

  DirectoryScope._(this.classes, this.selected, this.students);

  factory DirectoryScope(AppState state, String choice, {bool health = false}) {
    final teacher = state.teacher;
    final names = teacher?.allClassTeacherDisplayNames ?? <String>[];
    final ids = teacher?.allClassTeacherSectionIds.toSet() ?? <String>{};
    final classTeacherScope = names.isNotEmpty || ids.isNotEmpty;
    if (!health && !classTeacherScope) {
      names.addAll((teacher?.assignedClasses ?? const <String>[])
          .where((s) => s.isNotEmpty)
          .toSet());
    }
    final tokens = names
        .map(Teacher.normalizeClassToken)
        .where((t) => t.isNotEmpty)
        .toSet();
    final allowed = state.students.where((student) {
      final id = student.sectionId;
      if (ids.isNotEmpty && id != null && id.isNotEmpty) {
        return ids.contains(id);
      }
      if (names.isEmpty) return ids.isEmpty;
      return names.contains(student.studentClass) ||
          tokens.contains(Teacher.normalizeClassToken(student.studentClass));
    }).toList();
    if (names.isEmpty) {
      names.addAll(allowed
          .map((s) => s.studentClass)
          .where((s) => s.isNotEmpty)
          .toSet());
    }
    final selected = names.length == 1
        ? names.first
        : names.contains(choice)
            ? choice
            : '';
    if (selected.isEmpty) return DirectoryScope._(names, selected, allowed);
    final id = teacher?.resolveSectionId(selected);
    final token = Teacher.normalizeClassToken(selected);
    return DirectoryScope._(
        names,
        selected,
        allowed.where((student) {
          if (id != null &&
              id.isNotEmpty &&
              (student.sectionId?.isNotEmpty ?? false)) {
            return id == student.sectionId;
          }
          return selected == student.studentClass ||
              (token.isNotEmpty &&
                  token == Teacher.normalizeClassToken(student.studentClass));
        }).toList());
  }
}

class StudentDirectoryHeader extends StatefulWidget {
  final DirectoryScope scope;
  final Color color;
  final String title;
  final int count;
  final ValueChanged<String> onClassChanged;
  final ValueChanged<String> onSearch;
  const StudentDirectoryHeader(
      {super.key,
      required this.scope,
      required this.color,
      required this.title,
      required this.count,
      required this.onClassChanged,
      required this.onSearch});
  @override
  State<StudentDirectoryHeader> createState() => _StudentDirectoryHeaderState();
}

class _StudentDirectoryHeaderState extends State<StudentDirectoryHeader> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.read<AppState>().translate;
    final scope = widget.scope;
    final total = '${widget.count} ${tr("totalStudents")}';
    return ColoredBox(
        color: widget.color,
        child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(children: [
                Row(children: [
                  Material(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: const CircleBorder(),
                      child: const BackButton(color: Colors.white)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(widget.title,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.bold),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                        Text(
                            scope.classes.length == 1
                                ? '${scope.selected} • $total'
                                : total,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ])),
                  if (scope.classes.length > 1) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                        constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * .31),
                        child: ClassSelectorDropdown(
                            classes: ['', ...scope.classes],
                            labels: {'': tr('all')},
                            selectedClass: scope.selected,
                            accentColor: widget.color,
                            onChanged: widget.onClassChanged)),
                  ]
                ]),
                const SizedBox(height: 12),
                TextField(
                    controller: controller,
                    onChanged: widget.onSearch,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                        hintText: tr('searchStudents'),
                        prefixIcon:
                            const Icon(Icons.search, color: Colors.grey),
                        suffixIcon: controller.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: MaterialLocalizations.of(context)
                                    .deleteButtonTooltip,
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  controller.clear();
                                  widget.onSearch('');
                                }),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none))),
              ]),
            )));
  }
}

class StudentDirectoryList extends StatelessWidget {
  final Color color;
  final int count;
  final String emptyMessage;
  final Widget? emptyAction;
  final IndexedWidgetBuilder itemBuilder;
  const StudentDirectoryList(
      {super.key,
      required this.color,
      required this.count,
      required this.emptyMessage,
      this.emptyAction,
      required this.itemBuilder});
  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Expanded(
        child: Column(children: [
      if (state.rosterError != null)
        TextButton.icon(
            onPressed: state.refreshRoster,
            icon: const Icon(Icons.refresh),
            label: Text(state.rosterError!)),
      Expanded(
          child: state.isLoadingStudents && count == 0
              ? Center(child: CircularProgressIndicator(color: color))
              : RefreshIndicator(
                  onRefresh: state.refreshRoster,
                  color: color,
                  child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      itemCount: count == 0 ? 1 : count,
                      itemBuilder: count > 0
                          ? itemBuilder
                          : (context, index) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 36),
                              child: Column(children: [
                                Icon(Icons.search_off, color: color, size: 40),
                                const SizedBox(height: 12),
                                Text(emptyMessage, textAlign: TextAlign.center),
                                if (emptyAction != null) ...[
                                  const SizedBox(height: 12),
                                  emptyAction!
                                ],
                              ]))))),
    ]));
  }
}

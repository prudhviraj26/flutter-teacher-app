import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../constants/colors.dart';
import '../services/api_service.dart';
import '../state/app_state.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _isLoading = false;
  (int, String?)? _scope;
  String? _error;
  List<Map<String, dynamic>> _books = [];
  bool _showReturnedHistory = false;
  String _searchQuery = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = Provider.of<AppState>(context);
    final scope = (state.academicContext, state.activeYear?.id);
    if (scope == _scope) return;
    _scope = scope;
    _books = [];
    _isLoading = false;
    _loadBooks();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadBooks() async {
    if (_isLoading) return;
    final state = context.read<AppState>();
    final year = state.activeYear;
    final scope = state.academicContext;
    bool valid() =>
        mounted &&
        state.academicContext == scope &&
        state.activeYear?.id == year?.id;
    if (year == null) {
      setState(() => _error = state.translate('examYears'));
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final books = <String, Map<String, dynamic>>{};
      final seen = <String>{};
      String? after;
      do {
        final uri = Uri(path: '/library/my-books', queryParameters: {
          'teacherYearId': year.id,
          if (after != null) 'afterId': after,
        });
        final res = await ApiService.get(uri.toString());
        if (!valid()) return;
        if (res['yearId'] != year.id) throw const FormatException();
        for (final row in (res['items'] as List).cast<Map<String, dynamic>>()) {
          books[row['id'] as String] = row;
        }
        after = res['next'] as String?;
        if (after != null && !seen.add(after)) throw const FormatException();
      } while (after != null);
      setState(() {
        _books = books.values.toList()
          ..sort((a, b) =>
              (b['issuedAt'] as String).compareTo(a['issuedAt'] as String));
        _isLoading = false;
      });
    } catch (_) {
      if (!valid()) return;
      setState(() {
        _error = state.translate('syncStale');
        _isLoading = false;
      });
    }
  }

  String _formatDate(dynamic raw) {
    if (raw == null) return '—';
    final parsed = DateTime.tryParse(raw.toString());
    if (parsed == null) return '—';
    return DateFormat('dd MMM yyyy').format(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final teacherName = appState.teacher?.name ?? '';

    final query = _searchQuery.trim().toLowerCase();
    final filtered = _books.where((book) {
      if (query.isEmpty) return true;
      final title = (book['bookTitle'] ?? '').toString().toLowerCase();
      final author = (book['author'] ?? '').toString().toLowerCase();
      final code = (book['bookCode'] ?? '').toString().toLowerCase();
      return title.contains(query) ||
          author.contains(query) ||
          code.contains(query);
    }).toList();

    final issuedBooks =
        filtered.where((b) => b['status'] != 'RETURNED').toList();
    final returnedBooks =
        filtered.where((b) => b['status'] == 'RETURNED').toList();
    final isSearching = query.isNotEmpty;
    final showReturned = isSearching || _showReturnedHistory;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              appState.translate('library'),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            if (teacherName.isNotEmpty)
              Text(
                teacherName,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.refreshCw, size: 20),
            onPressed: _loadBooks,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: appState.translate('searchBooks'),
                hintStyle:
                    const TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                prefixIcon: const Icon(LucideIcons.search,
                    size: 18, color: Color(0xFF64748B)),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(LucideIcons.x,
                            size: 16, color: Color(0xFF64748B)),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.primary),
                ),
              ),
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.primary))
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(LucideIcons.alertCircle,
                                  size: 40, color: AppColors.destructive),
                              const SizedBox(height: 12),
                              Text(_error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: AppColors.textMuted)),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                onPressed: _loadBooks,
                                style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.primary,
                                    foregroundColor: Colors.white),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadBooks,
                        color: AppColors.primary,
                        child: filtered.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  const SizedBox(height: 90),
                                  Center(
                                    child: Column(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(18),
                                          decoration: BoxDecoration(
                                            color: AppColors.primary
                                                .withValues(alpha: 0.1),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(
                                              LucideIcons.bookOpen,
                                              size: 36,
                                              color: AppColors.primary),
                                        ),
                                        const SizedBox(height: 14),
                                        Text(
                                          appState.translate(isSearching
                                              ? 'noBooksMatching'
                                              : 'noBooksIssued'),
                                          style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF334155)),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding:
                                    const EdgeInsets.fromLTRB(16, 16, 16, 24),
                                children: [
                                  if (issuedBooks.isNotEmpty) ...[
                                    Text(
                                      '${appState.translate('currentlyIssued').toUpperCase()} (${issuedBooks.length})',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 0.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    ...issuedBooks.map((book) =>
                                        _buildBookCard(appState, book)),
                                  ],
                                  if (returnedBooks.isNotEmpty)
                                    _buildReturnedHistorySection(
                                        appState,
                                        returnedBooks,
                                        showReturned,
                                        isSearching),
                                ],
                              ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildReturnedHistorySection(
    AppState appState,
    List<Map<String, dynamic>> returnedBooks,
    bool isExpanded,
    bool isSearching,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        InkWell(
          onTap: isSearching
              ? null
              : () =>
                  setState(() => _showReturnedHistory = !_showReturnedHistory),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isExpanded
                    ? AppColors.primary.withValues(alpha: 0.5)
                    : const Color(0xFFCBD5E1),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x08000000),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(LucideIcons.history,
                          size: 16, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${appState.translate('returnedHistory')} (${returnedBooks.length})',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
                if (!isSearching)
                  Row(
                    children: [
                      Text(
                        appState.translate(isExpanded ? 'hide' : 'show'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        isExpanded
                            ? LucideIcons.chevronUp
                            : LucideIcons.chevronDown,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (isExpanded) ...[
          const SizedBox(height: 10),
          ...returnedBooks.map((book) => _buildBookCard(appState, book)),
        ],
      ],
    );
  }

  Widget _buildBookCard(AppState appState, Map<String, dynamic> book) {
    final displayStatus =
        (book['displayStatus'] ?? book['status'] ?? 'ISSUED').toString();
    final isOverdue = displayStatus == 'OVERDUE';
    final isReturned = displayStatus == 'RETURNED';

    final Color badgeBg = isOverdue
        ? const Color(0xFFFEF2F2)
        : isReturned
            ? const Color(0xFFECFDF5)
            : const Color(0xFFEFF6FF);
    final Color badgeText = isOverdue
        ? const Color(0xFFB91C1C)
        : isReturned
            ? const Color(0xFF047857)
            : const Color(0xFF1D4ED8);
    final String badgeLabel = isOverdue
        ? appState.translate('statusOverdue')
        : isReturned
            ? appState.translate('statusReturned')
            : appState.translate('statusIssued');

    final subtitleParts = <String>[
      if ((book['author'] ?? '').toString().trim().isNotEmpty)
        book['author'].toString(),
      if ((book['bookCode'] ?? '').toString().trim().isNotEmpty)
        '#${book['bookCode']}',
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOverdue ? const Color(0xFFFECACA) : const Color(0xFFE2E8F0),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isReturned
                  ? const Color(0xFFECFDF5)
                  : AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isReturned ? LucideIcons.bookCheck : LucideIcons.bookOpen,
              size: 20,
              color: isReturned ? const Color(0xFF047857) : AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        (book['bookTitle'] ?? '').toString(),
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badgeLabel.toUpperCase(),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: badgeText,
                        ),
                      ),
                    ),
                  ],
                ),
                if (subtitleParts.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitleParts.join(' • '),
                    style: const TextStyle(
                        fontSize: 12.5, color: Color(0xFF64748B)),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text(
                      '${appState.translate('issuedOn')}: ${_formatDate(book['issuedAt'])}',
                      style: const TextStyle(
                          fontSize: 11.5, color: Color(0xFF475569)),
                    ),
                    if (!isReturned && book['dueDate'] != null)
                      Text(
                        '${appState.translate('dueOn')}: ${_formatDate(book['dueDate'])}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight:
                              isOverdue ? FontWeight.bold : FontWeight.w500,
                          color: isOverdue
                              ? const Color(0xFFB91C1C)
                              : const Color(0xFF475569),
                        ),
                      ),
                    if (isReturned && book['returnedAt'] != null)
                      Text(
                        '${appState.translate('returnedOn')}: ${_formatDate(book['returnedAt'])}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF047857),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

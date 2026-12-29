import '../services/notification_navigation_service.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../constants/colors.dart';
import '../widgets/menu_card.dart';
import '../widgets/bottom_nav_bar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  bool _isNavigating = false;
  Timer? _homePollingTimer;

  void _safeNavigate(String routeName) {
    if (_isNavigating) return;
    _isNavigating = true;
    Navigator.pushNamed(context, routeName).then((_) {
      if (mounted) {
        _isNavigating = false;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        NotificationNavigationService.checkInitialNotification();
        NotificationNavigationService.requestPermissionAndRegister();
      }
    });
    // Auto-refresh chat conversations every 30s while active on HomeScreen
    _homePollingTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        final appState = Provider.of<AppState>(context, listen: false);
        if (appState.loggedIn) {
          appState.fetchParentConversations();
        }
      }
    });
  }

  @override
  void dispose() {
    _homePollingTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) {
        final appState = Provider.of<AppState>(context, listen: false);
        appState.syncLiveData();
        NotificationNavigationService.syncTokenIfNeeded();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final teacher = appState.teacher;
    
    if (teacher == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }


    final String schoolName = appState.currentSchoolName;

    final String designationText = teacher.designation == 'Class Teacher'
        ? appState.translate('classTeacher')
        : appState.translate('subjectTeacher');

    final String formattedClasses = teacher.formatAssignedClasses(maxInline: 2);
    final String assignedClassText = formattedClasses.isNotEmpty
        ? ' • $formattedClasses'
        : '';

    return Scaffold(
      body: Column(
        children: [
          // Header Bar
          Container(
            color: AppColors.primary,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // School Logo / Icon (Crisp white elevated card matching Parent App)
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black12,
                            blurRadius: 4,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: appState.schoolLogoBytes != null
                          ? Padding(
                              padding: const EdgeInsets.all(4),
                              child: Image.memory(
                                appState.schoolLogoBytes!,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            )
                          : (appState.schoolLogoUrl != null && appState.schoolLogoUrl!.isNotEmpty
                              ? Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Image.network(
                                    appState.schoolLogoUrl!,
                                    fit: BoxFit.contain,
                                    gaplessPlayback: true,
                                    errorBuilder: (context, error, stackTrace) => const Icon(
                                      Icons.school,
                                      color: AppColors.primary,
                                      size: 24,
                                    ),
                                  ),
                                )
                              : const Center(
                                  child: Icon(
                                    Icons.school,
                                    color: AppColors.primary,
                                    size: 24,
                                  ),
                                )),
                    ),
                    const SizedBox(width: 12),
                    
                    // School Name & Teacher details
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            schoolName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${appState.translate('hello')}, ${teacher.firstName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '$designationText$assignedClassText',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    
                    // Profile Avatar Button (40x40 symmetry)
                    GestureDetector(
                      onTap: () => Navigator.pushNamed(context, '/profile'),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                        padding: const EdgeInsets.all(2),
                        child: CircleAvatar(
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.primary,
                          backgroundImage: appState.profilePicProvider ??
                              (teacher.photoUrl != null && teacher.photoUrl!.isNotEmpty
                                  ? NetworkImage(teacher.photoUrl!)
                                  : null) as ImageProvider?,
                          child: (appState.profilePicProvider == null && (teacher.photoUrl == null || teacher.photoUrl!.isEmpty))
                              ? Text(
                                  teacher.name.isNotEmpty ? teacher.name[0] : 'T',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          
          // Menu Grid & Scrollable Content
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => appState.loadLiveData(),
              color: AppColors.primary,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  children: [
                    if (appState.rosterError != null)
                      TextButton.icon(
                        onPressed: () => appState.loadLiveData(),
                        icon: const Icon(Icons.refresh),
                        label: Text(appState.rosterError!),
                      ),
                    MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: GridView.count(
                        padding: EdgeInsets.zero,
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.15,
                    children: [
                      // Announcement
                      MenuCard(
                        icon: Icons.campaign_outlined,
                        title: appState.translate('announcement'),
                        subtitle: appState.translate('postUpdates'),
                        backgroundColor: AppColors.secondary,
                        badgeCount: appState.unreadAnnouncementsCount,
                        onTap: () => _safeNavigate('/announcement'),
                      ),
                      // Class Update
                      MenuCard(
                        icon: Icons.menu_book_outlined,
                        title: appState.translate('classUpdate'),
                        subtitle: appState.translate('homeworkAndClasswork'),
                        backgroundColor: AppColors.primary,
                        badgeCount: appState.unreadClassUpdatesCount,
                        onTap: () => _safeNavigate('/class-update'),
                      ),
                      // Attendance
                      MenuCard(
                        icon: Icons.assignment_turned_in_outlined,
                        title: appState.translate('attendance'),
                        subtitle: appState.translate('markDailyAttendance'),
                        backgroundColor: AppColors.primary,
                        onTap: () => _safeNavigate('/attendance'),
                      ),
                      // Students
                      MenuCard(
                        icon: Icons.people_outline,
                        title: appState.translate('students'),
                        subtitle: formattedClasses.isNotEmpty
                            ? formattedClasses
                            : appState.translate('studentRoster'),
                        backgroundColor: AppColors.secondary,
                        onTap: () => _safeNavigate('/students'),
                      ),
                      // Parent Connect
                      MenuCard(
                        icon: Icons.chat_bubble_outline,
                        title: appState.translate('parentConnect'),
                        subtitle: appState.translate('messageParents'),
                        backgroundColor: AppColors.secondary,
                        badgeCount: appState.unreadParentMessagesCount,
                        onTap: () => _safeNavigate('/parent-connect'),
                      ),
                      // School Notice
                      MenuCard(
                        icon: Icons.volume_up_outlined,
                        title: appState.language == 'mr'
                            ? 'शाळेच्या सूचना'
                            : appState.language == 'hi'
                                ? 'स्कूल नोटिस'
                                : 'School Notice',
                        subtitle: appState.language == 'mr'
                            ? 'शाळेचे परिपत्रक पहा'
                            : appState.language == 'hi'
                                ? 'स्कूल सर्कुलर देखें'
                                : 'View school circulars',
                        backgroundColor: AppColors.primary,
                        badgeCount: appState.unreadSchoolNoticesCount,
                        onTap: () => _safeNavigate('/school-notice'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                  
                  // View All Section Button
                  ElevatedButton(
                    onPressed: () => _safeNavigate('/all-sections'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      backgroundColor: AppColors.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      elevation: 2,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          appState.language == 'mr'
                              ? 'सर्व विभाग पहा'
                              : appState.language == 'hi'
                                  ? 'सभी अनुभाग देखें'
                                  : 'View All Section',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Icon(
                          Icons.arrow_forward,
                          color: AppColors.secondary,
                          size: 24,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
    bottomNavigationBar: const CustomBottomNavBar(currentRoute: '/home'),
    );
  }
}

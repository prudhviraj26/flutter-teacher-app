import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:school_teacher_app/constants/colors.dart';
import 'package:school_teacher_app/constants/translations.dart';
import 'package:school_teacher_app/models/models.dart';
import 'package:school_teacher_app/screens/all_sections_screen.dart';
import 'package:school_teacher_app/screens/holiday_event_screens.dart';
import 'package:school_teacher_app/state/app_state.dart';

class _State extends ChangeNotifier implements AppState {
  @override
  final String language;
  _State(this.language);
  @override
  bool examinationsEnabled = true;
  @override
  List<Album> get albums => [];
  @override
  bool get isGalleryLoading => false;
  @override
  String translate(String key) =>
      (switch (language) {
        'mr' => AppTranslations.mr,
        'hi' => AppTranslations.hi,
        _ => AppTranslations.en,
      })[key] ??
      key;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName.toString().contains('unread')) return 0;
    return super.noSuchMethod(invocation);
  }
}

void main() {
  for (final lang in ['en', 'mr', 'hi']) {
    testWidgets('Gallery and results retain their position and colors in $lang',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = _State(lang);
      final t = state.translate;
      Future<void> render(Widget screen) async {
        await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
            value: state, child: MaterialApp(home: screen)));
        await tester.pumpAndSettle();
      }

      await render(const AllSectionsScreen());
      await tester.scrollUntilVisible(find.text(t('examResults')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      void checkTile(String label, String left, Color color) {
        final tile = find.text(t(label));
        final anchor = find.text(t(left));
        expect(tester.getCenter(tile).dx,
            greaterThan(tester.getCenter(anchor).dx));
        expect(
            tester.getCenter(tile).dy, closeTo(tester.getCenter(anchor).dy, 1));
        final box = tester.widget<Container>(
            find.ancestor(of: tile, matching: find.byType(Container)).first);
        expect((box.decoration as BoxDecoration).color, color);
      }

      checkTile('examResults', 'examinations', AppColors.secondary);
      checkTile('gallery', 'parentConnect', AppColors.primary);
      await render(const GalleryScreen());
      expect(tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
          AppColors.primary);
      await render(AlbumDetailScreen(
          album: Album(id: 'a', title: 'Sports', coverPhoto: '', photos: [])));
      expect(tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
          AppColors.primary);
      expect(find.text(t('galleryNoPhotos')), findsOneWidget);
    });
  }
}

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:school_teacher_app/services/private_media_cache.dart';
import 'package:school_teacher_app/services/attachment_upload_session.dart';
import 'package:school_teacher_app/services/mobile_compressor.dart';

class TestPaths extends PathProviderPlatform {
  final dir = Directory.systemTemp.createTempSync('teacher-media-test-');
  @override
  Future<String?> getApplicationSupportPath() async => dir.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestPaths lab;
  setUp(() {
    final previous = PathProviderPlatform.instance;
    lab = TestPaths();
    PathProviderPlatform.instance = lab;
    addTearDown(() async {
      PathProviderPlatform.instance = previous;
      await lab.dir.delete(recursive: true);
    });
  });
  MediaScope scope([String owner = 'school_teacher', int year = 2026]) =>
      MediaScope(owner, 'year-$year', DateTime(year, 4),
          DateTime(year + 1, 3, 31), () => true);
  const url = 'https://fixture.invalid/abc.jpg';
  bool yes() => true;

  for (final variant in ['preview', 'original']) {
    test(
        '$variant shares first transfer and reopens across renewed signatures and scope instances',
        () async {
      var gets = 0;
      await http.runWithClient(() async {
        Future<File?> open(int sig) =>
            scope().read('$url?sig=$sig', variant: variant, authorized: yes);
        final pair = await Future.wait([open(1), open(2)]);
        expect(pair.every((file) => file != null), isTrue);
        expect(pair.first!.path, pair.last!.path);
        expect(await pair.first!.length(), 4096);
        expect((await open(3))!.path, pair.first!.path);
        expect(gets, 1);
        expect(
            await scope().read(url, variant: variant, authorized: () => false),
            isNull);
        expect(gets, 1);
        await pair.first!.writeAsBytes(List.filled(4096, 9));
        expect((await (await open(4))!.readAsBytes()).first, 1);
        expect(gets, 2);
        await scope()
            .read('$url?versionid=2', variant: variant, authorized: yes);
        await scope('another').read(url, variant: variant, authorized: yes);
        await scope().read(url,
            variant: variant == 'preview' ? 'original' : 'preview',
            authorized: yes);
        expect(gets, 5);
      },
          () => MockClient((_) async {
                gets++;
                return http.Response.bytes(List.filled(4096, 1), 200);
              }));
    });
  }

  test(
      'incomplete or revoked download leaves no usable file and retry succeeds',
      () async {
    var count = 0;
    var access = true;
    await http.runWithClient(() async {
      Future<File?> open() => scope()
          .read(url, variant: 'original', authorized: () => access, size: 2);
      expect(await open(), isNull);
      expect(await open(), isNull);
      expect(lab.dir.listSync(recursive: true).whereType<File>(), isEmpty);
      access = true;
      expect(await open(), isNotNull);
      expect(count, 3);
    },
        () => MockClient((_) async {
              count++;
              if (count == 2) access = false;
              return http.Response.bytes(count == 1 ? [1] : [1, 2], 200);
            }));
  });

  test('cleanup touches verified prior-year owner media and partials only',
      () async {
    await http.runWithClient(() async {
      Future<File> open(MediaScope s) async =>
          (await s.read(url, variant: 'original', authorized: yes))!;
      final old = await open(scope('school_teacher', 2025));
      final other = await open(scope('school_other', 2025));
      final future = await open(scope('school_teacher', 2027));
      final now = await open(scope());
      final part = await File('${now.path}.part').writeAsString('partial');
      final draft =
          await File('${old.parent.path}/draft.pdf').writeAsString('draft');
      final saved =
          await File('${lab.dir.path}/saved.jpg').writeAsString('saved');
      await scope().cleanup();
      expect(await old.exists(), isFalse);
      expect(await part.exists(), isFalse);
      for (final f in [other, future, now, draft, saved]) {
        expect(await f.exists(), isTrue);
      }
    }, () => MockClient((_) async => http.Response.bytes([1, 2], 200)));
  });

  test(
      'manual upload retry reuses confirmed files and rechecks changed contents',
      () async {
    final session = AttachmentUploadSession();
    final a = await File('${lab.dir.path}/a.pdf').writeAsBytes([1]);
    final b = await File('${lab.dir.path}/b.pdf').writeAsBytes([2]);
    var count = 0;
    Future<Map<String, dynamic>> send(File file) => session.prepare(
        file, file.uri.pathSegments.last, 1, yes,
        compress: (f) async => CompressionResult(
            file: f, type: 'pdf', originalSizeBytes: 1, compressedSizeBytes: 1),
        upload: (f) async => ++count == 2 ? null : {'blobPath': 'blob-$count'});
    await send(a);
    await expectLater(send(b), throwsA(isA<HttpException>()));
    expect((await send(a))['blobPath'], 'blob-1');
    expect((await send(b))['blobPath'], 'blob-3');
    await a.writeAsBytes([3]);
    expect((await send(a))['blobPath'], 'blob-4');
    expect(await b.exists(), isTrue);
  });
}

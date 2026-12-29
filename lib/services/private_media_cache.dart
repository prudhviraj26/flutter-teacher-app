import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'api_service.dart';

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

// Azure signs a URL again without changing the underlying blob version.
String mediaIdentity(String url) {
  final uri = Uri.parse(url);
  final query = uri.queryParameters;
  return jsonEncode([
    uri.scheme,
    uri.authority,
    uri.path,
    query['versionid'],
    query['snapshot'],
    query['v'],
    query['revision'],
    query['etag']
  ]);
}

class MediaScope {
  final String owner, year;
  final DateTime start, end;
  final bool Function() valid;
  MediaScope(this.owner, this.year, this.start, this.end, this.valid);

  String get _directory =>
      '${end.toIso8601String().substring(0, 10)}_${_digest(year)}';
  Future<Directory> get _root async {
    final root = await getApplicationSupportDirectory();
    return Directory('${root.path}/teacher_media/${_digest(owner)}');
  }

  // Only files created by this cache are candidates. Never traverse links or
  // other owners, download folders, draft storage, or upload staging areas.
  Future<void> cleanup() async {
    final root = await _root;
    if (!valid() || !await root.exists()) return;
    final layout = RegExp(r'^(\d{4}-\d\d-\d\d)_([a-f0-9]{64})$');
    final artifact =
        RegExp(r'^[a-f0-9]{64}\.[a-z0-9]{1,12}(?:\.sha256)?(?:\.part)?$');
    await for (final entry in root.list(followLinks: false)) {
      if (!valid()) return;
      if (entry is! Directory) continue;
      final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final match = layout.firstMatch(name);
      if (match == null) continue;
      final last = DateTime.tryParse(match[1]!);
      if (last == null || last.toIso8601String().substring(0, 10) != match[1]) {
        continue;
      }
      final prior = match[2] != _digest(year) &&
          last.isBefore(DateTime(start.year, start.month, start.day));
      await for (final file in entry.list(followLinks: false)) {
        if (!valid()) return;
        if (file is! File || !artifact.hasMatch(file.uri.pathSegments.last)) {
          continue;
        }
        final partial = file.path.endsWith('.part');
        if ((!prior && !partial) || _writing.contains(file.path)) continue;
        try {
          await file.delete();
        } on FileSystemException {/* Retry next session. */}
      }
    }
  }

  static final _pending = <String, Future<File?>>{};
  static final _writing = <String>{};

  Future<File?> read(String url,
      {required String variant,
      required bool Function() authorized,
      String? filename,
      int? size,
      void Function(double)? progress,
      bool cacheOnly = false}) async {
    bool allowed() => valid() && authorized();
    if (!allowed() || url.isEmpty) return null;
    try {
      final uri = Uri.parse(url);
      if (!['https', 'http'].contains(uri.scheme) || uri.host.isEmpty) {
        return null;
      }
      final suffix = RegExp(r'\.([a-z0-9]{1,12})$')
              .firstMatch((filename ?? uri.path).toLowerCase())?[1] ??
          'bin';
      final key = _digest(jsonEncode([variant, mediaIdentity(url), size]));
      final root = await _root;
      final file = File('${root.path}/$_directory/$key.$suffix');
      if (!allowed()) return null;
      final stamp = File('${file.path}.sha256');
      Future<File?> load() async {
        if (await file.exists() && await stamp.exists()) {
          final length = await file.length();
          if (length > 0 &&
              (size == null || size == length) &&
              (await sha256.bind(file.openRead()).first).toString() ==
                  await stamp.readAsString()) {
            return file;
          }
        }
        if (cacheOnly || !allowed()) return null;
        await file.parent.create(recursive: true);
        final part = File('${file.path}.part');
        final check = File('${stamp.path}.part');
        _writing.addAll([part.path, check.path]);
        final client = http.Client();
        try {
          final res = await client
              .send(http.Request('GET', uri))
              .timeout(ApiService.readTimeout);
          if (res.statusCode != 200 || !allowed()) return null;
          final expected = res.contentLength;
          var bytes = 0;
          final sink = part.openWrite();
          try {
            await sink.addStream(
                res.stream.timeout(ApiService.readTimeout).map((chunk) {
              if (!allowed()) throw StateError('Media access changed');
              bytes += chunk.length;
              if (expected != null && expected > 0) {
                progress?.call((bytes / expected).clamp(0, 1));
              }
              return chunk;
            }));
          } finally {
            await sink.close();
          }
          if (bytes == 0 ||
              (expected != null && bytes != expected) ||
              (size != null && bytes != size) ||
              await part.length() != bytes) {
            return null;
          }
          await check.writeAsString(
              (await sha256.bind(part.openRead()).first).toString(),
              flush: true);
          if (!allowed()) return null;
          await part.rename(file.path);
          await check.rename(stamp.path);
          return file;
        } finally {
          client.close();
          for (final temp in [part, check]) {
            try {
              if (await temp.exists()) await temp.delete();
            } on FileSystemException {/* next cleanup */}
            _writing.remove(temp.path);
          }
        }
      }

      final result = cacheOnly
          ? await load()
          : await _pending.putIfAbsent(
              file.path,
              () => load().whenComplete(() {
                    _pending.remove(file.path);
                  }));
      return allowed() ? result : null;
    } catch (_) {
      return null;
    }
  }
}

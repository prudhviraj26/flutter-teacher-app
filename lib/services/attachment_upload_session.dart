import 'dart:io';
import 'package:crypto/crypto.dart';
import 'mobile_compressor.dart';
import 'teacher_data_service.dart';

/// Holds only confirmed uploads for the form that initiated them.
class AttachmentUploadSession {
  final _confirmed = <(int, String, String), Map<String, dynamic>>{};
  void clear() => _confirmed.clear();

  Future<Map<String, dynamic>> prepare(
    File file,
    String name,
    int scope,
    bool Function() current, {
    Future<CompressionResult> Function(File)? compress,
    Future<Map<String, dynamic>?> Function(File)? upload,
  }) async {
    void check() {
      if (!current()) throw StateError('Teacher context changed');
    }

    check();
    final key =
        (scope, name, (await sha256.bind(file.openRead()).first).toString());
    check();
    final cached = _confirmed[key];
    if (cached != null) return cached;
    final result =
        await (compress ?? MobileCompressor.compressAttachment)(file);
    check();
    final send = upload ?? TeacherDataService.uploadAttachment;
    final original = await send(result.file);
    check();
    if (original == null ||
        (original['blobPath'] as String?)?.isNotEmpty != true) {
      throw const HttpException('Upload not confirmed');
    }
    Map<String, dynamic>? preview;
    if (result.thumbnailFile != null) {
      preview = await send(result.thumbnailFile!);
      check();
    }
    return _confirmed[key] = {
      'name': name,
      'blobPath': original['blobPath'],
      'sizeBytes': result.compressedSizeBytes,
      'contentType': original['contentType'] ?? 'application/octet-stream',
      'type': result.type,
      if (preview?['blobPath'] != null)
        'thumbnailBlobPath': preview!['blobPath'],
      if (preview?['readUrl'] != null) 'thumbnailUrl': preview!['readUrl'],
    };
  }
}

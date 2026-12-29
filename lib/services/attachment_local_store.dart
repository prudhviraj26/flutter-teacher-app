import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/colors.dart';
import '../state/app_state.dart';
import 'private_media_cache.dart';

class AttachmentLocalStore {
  static final _opening = <String>{};

  static Future<void> openAttachment({
    required BuildContext context,
    required String sourceId,
    required String url,
    String? originalFileName,
  }) async {
    final state = context.read<AppState>();
    final scope = state.mediaScope;
    if (scope == null || url.isEmpty) return;
    final id = mediaIdentity(url);
    final attachment = state.currentAttachment(sourceId, id);
    if (attachment == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Refresh the notice to open this attachment.')));
      return;
    }
    final key = '${scope.owner}/${scope.year}/$id';
    if (!_opening.add(key)) return;
    bool authorized() => state.currentAttachment(sourceId, id) != null;
    final size = attachment.sizeBytes;
    try {
      final name = originalFileName ?? attachment.name;
      final activeUrl = attachment.url;
      final cached = await scope.read(activeUrl,
          variant: 'original',
          filename: name,
          size: size > 0 ? size : null,
          authorized: authorized,
          cacheOnly: true);
      if (!context.mounted || !scope.valid() || !authorized()) return;
      var file = cached;
      if (file == null) {
        double progress = 0;
        StateSetter? dialogSetState;
        BuildContext? progressContext;
        final nav = Navigator.of(context, rootNavigator: true);
        final dialog = DialogRoute<void>(
          context: context,
          barrierDismissible: false,
          builder: (dlgContext) {
            return StatefulBuilder(
              builder: (ctx, setState) {
                progressContext = ctx;
                dialogSetState = setState;
                return Dialog(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.download_rounded,
                              color: AppColors.primary, size: 36),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Downloading Attachment',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          originalFileName ?? 'Please wait...',
                          style:
                              const TextStyle(fontSize: 12, color: Colors.grey),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: progress > 0 ? progress : null,
                            minHeight: 6,
                            backgroundColor: const Color(0xFFF1F5F9),
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          progress > 0
                              ? '${(progress * 100).toInt()}%'
                              : 'Connecting...',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );

        nav.push(dialog);
        try {
          file = await scope.read(activeUrl,
              variant: 'original',
              filename: name,
              size: size > 0 ? size : null,
              authorized: authorized, progress: (p) {
            if (progressContext?.mounted == true) {
              dialogSetState?.call(() => progress = p);
            }
          });
        } finally {
          if (dialog.isActive && nav.mounted) nav.removeRoute(dialog);
        }
      }
      if (!context.mounted || !scope.valid() || !authorized()) return;
      if (file != null) {
        final result = await OpenFilex.open(file.path);
        if (result.type == ResultType.done) return;
      }
      if (!context.mounted || !scope.valid() || !authorized()) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Could not open the attachment.'),
        action: SnackBarAction(
            label: 'Open link',
            onPressed: () async {
              if (scope.valid() && authorized()) {
                await launchUrl(Uri.parse(activeUrl),
                    mode: LaunchMode.externalApplication);
              }
            }),
      ));
    } finally {
      _opening.remove(key);
    }
  }
}

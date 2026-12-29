import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import 'private_media_cache.dart';

class VeyhoCachedImage extends StatefulWidget {
  final String mediaId;
  final bool isThumbnail;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget? errorWidget;

  const VeyhoCachedImage({
    super.key,
    required this.mediaId,
    this.isThumbnail = true,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
  });

  @override
  State<VeyhoCachedImage> createState() => _VeyhoCachedImageState();
}

class _VeyhoCachedImageState extends State<VeyhoCachedImage> {
  File? _localFile;
  bool _isLoading = true;

  int _request = 0;
  (int, String?, String, bool)? _last;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve(Provider.of<AppState>(context));
  }

  @override
  void didUpdateWidget(covariant VeyhoCachedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolve(context.read<AppState>());
  }

  void _resolve(AppState state) {
    final scope = state.mediaScope;
    final media = widget.mediaId;
    final thumb = widget.isThumbnail;
    final url = state.currentGalleryUrl(media, thumb);
    final identity = (state.academicContext, url, media, thumb);
    if (_last == identity) return;
    _last = identity;
    final request = ++_request;
    _localFile = null;
    _isLoading = scope != null && url != null;
    if (scope == null || url == null) return;
    final blob = mediaIdentity(url);
    bool allowed() {
      final current = state.currentGalleryUrl(media, thumb);
      return current != null && mediaIdentity(current) == blob;
    }

    scope
        .read(url, variant: thumb ? 'preview' : 'original', authorized: allowed)
        .then((file) {
      if (!mounted || request != _request) return;
      setState(() {
        _localFile = file;
        _isLoading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_localFile != null) {
      return Image.file(
        _localFile!,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        errorBuilder: (context, error, stackTrace) {
          return widget.errorWidget ??
              Container(
                width: widget.width,
                height: widget.height,
                color: const Color(0xFFF1F5F9),
                child: const Icon(Icons.broken_image_rounded,
                    size: 28, color: Color(0xFF94A3B8)),
              );
        },
      );
    }

    if (_isLoading) {
      return widget.placeholder ??
          Container(
            width: widget.width,
            height: widget.height,
            color: const Color(0xFFF1F5F9),
            alignment: Alignment.center,
            child: const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF0D9488)),
              ),
            ),
          );
    }

    return widget.errorWidget ??
        Container(
          width: widget.width,
          height: widget.height,
          color: const Color(0xFFF1F5F9),
          alignment: Alignment.center,
          child: const Icon(Icons.image_not_supported_rounded,
              size: 26, color: Color(0xFF94A3B8)),
        );
  }
}

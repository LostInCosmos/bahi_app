import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/api/api_client.dart';
import '../../invoice/data/invoice_api.dart';

/// One prescription photo, fetched with the auth header through the shared
/// bill-image cache. Never throws: a photo that will not load is drawn as a
/// broken-image icon and takes nothing else down with it.
class PrescriptionImage extends StatefulWidget {
  final String path;

  /// The server's size step: 320, 640 or 1280.
  final int width;
  final BoxFit fit;

  /// Test hook: stands in for the server fetch.
  final Future<Uint8List> Function(String path, int width)? loader;

  const PrescriptionImage(
      {super.key,
      required this.path,
      this.width = 320,
      this.fit = BoxFit.cover,
      this.loader});

  @override
  State<PrescriptionImage> createState() => _PrescriptionImageState();
}

class _PrescriptionImageState extends State<PrescriptionImage> {
  late Future<Uint8List?> _bytes = _load();

  Future<Uint8List?> _load() async {
    try {
      final loader = widget.loader;
      if (loader != null) return await loader(widget.path, widget.width);
      return await ApiClient.instance
          .fetchImage(widget.path, width: widget.width);
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(PrescriptionImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.width != widget.width) _bytes = _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return ColoredBox(
              color: colors.surfaceContainerHighest,
              child: const Center(
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))));
        }
        final bytes = snap.data;
        if (bytes == null) {
          return ColoredBox(
              color: colors.surfaceContainerHighest,
              child: Icon(Icons.broken_image_outlined,
                  color: colors.onSurfaceVariant));
        }
        // Decoded at the size drawn, not the size photographed (see BillThumbnail).
        return Image.memory(bytes,
            fit: widget.fit, gaplessPlayback: true, cacheWidth: widget.width);
      },
    );
  }
}

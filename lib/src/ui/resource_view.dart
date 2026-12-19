import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../api/media_transport.dart';
import '../api/models.dart';
import 'selection_controller.dart';

/// Both layouts share activation, selection, and file actions.
class ResourceView extends StatelessWidget {
  const ResourceView({
    super.key,
    required this.grid,
    required this.items,
    required this.client,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    required this.onActions,
  });

  final bool grid;
  final List<FbResource> items;
  final FileBrowserClient client;
  final bool selecting;
  final ValueChanged<FbResource> onTap;
  final ValueChanged<FbResource> onLongPress;
  final ValueChanged<FbResource> onActions;

  @override
  Widget build(BuildContext context) {
    if (!grid) {
      return SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: _tile(context, index),
        ),
      );
    }
    return SliverLayoutBuilder(builder: (context, constraints) {
      final width = constraints.crossAxisExtent;
      final columns = (width / 170).round().clamp(2, 6);
      final side = (width - 12 * (columns - 1)) / columns;
      return SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 12,
          mainAxisSpacing: 10,
          mainAxisExtent: side + 48,
        ),
        itemCount: items.length,
        itemBuilder: _tile,
      );
    });
  }

  Widget _tile(BuildContext context, int index) {
    if (!selecting) return _content(context, index, false);
    return Selector<SelectionController, bool>(
      selector: (_, s) => s.isSelected(items[index].path),
      builder: (context, selected, _) => _content(context, index, selected),
    );
  }

  Widget _content(BuildContext context, int index, bool selected) {
    final item = items[index];
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = Text(item.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: grid ? theme.textTheme.titleSmall : theme.textTheme.titleMedium);
    final action = !selecting
        ? IconButton(
            tooltip: AppLocalizations.of(context).itemActions(item.name),
            icon: const Icon(Icons.more_vert_rounded),
            onPressed: () => onActions(item),
          )
        : SizedBox.square(
            dimension: 48,
            child: Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: selected ? colors.primary : colors.outline),
          );
    final preview = FilePreview(item: item, client: client, large: grid);
    final modified = grid ? null : item.modifiedAt?.toLocal();
    final details = [
      if (!grid && !item.isDir) formatBytes(item.size),
      if (modified != null)
        MaterialLocalizations.of(context).formatMediumDate(modified),
    ];
    const outer = Radius.circular(25);
    const inner = Radius.circular(5);
    final shape = BorderRadius.vertical(
      top: grid || selected || index == 0 ? outer : inner,
      bottom: grid || selected || index == items.length - 1 ? outer : inner,
    );
    return Semantics(
      selected: selected,
      child: Material(
        color: selected
            ? colors.primaryContainer
            : grid
                ? Colors.transparent
                : colors.surfaceContainerLow,
        borderRadius: shape,
        clipBehavior: Clip.antiAlias,
        animationDuration: const Duration(milliseconds: 180),
        child: InkWell(
          onTap: () => onTap(item),
          onLongPress: () => onLongPress(item),
          child: grid
              ? Column(children: [
                  Expanded(
                    child: AnimatedPadding(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      padding: EdgeInsets.all(selected ? 7 : 0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(selected ? 18 : 24),
                        child: ColoredBox(
                          color: colors.surfaceContainerLow,
                          child: SizedBox.expand(child: preview),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: Row(children: [
                      const SizedBox(width: 8),
                      Expanded(child: label),
                      action,
                    ]),
                  ),
                ])
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 76),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
                    child: Row(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox.square(dimension: 44, child: preview),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            label,
                            if (details.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(details.join('  ·  '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium!.copyWith(
                                      color: colors.onSurfaceVariant)),
                            ],
                          ],
                        ),
                      ),
                      action,
                    ]),
                  ),
                ),
        ),
      ),
    );
  }
}

class FilePreview extends StatelessWidget {
  const FilePreview(
      {super.key,
      required this.item,
      required this.client,
      this.large = false});

  final FbResource item;
  final FileBrowserClient client;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (item.isDir) {
      return Center(
          child: CustomPaint(
        size: Size.square(large ? 76 : 44),
        painter: const _FolderPainter(),
      ));
    }
    if (item.isViewableMedia && item.canDownload) {
      final url = client.previewUri(item.path);
      return Stack(
        fit: StackFit.expand,
        children: [
          CachedNetworkImage(
            imageUrl: url.toString(),
            cacheKey: client.previewCacheKey(url),
            httpHeaders: PreviewCache.headersFor(client),
            fit: BoxFit.cover,
            placeholder: (_, __) =>
                ColoredBox(color: colors.surfaceContainerHigh),
            errorWidget: (_, __, ___) => Icon(
              item.isVideo ? Icons.movie_outlined : Icons.broken_image_outlined,
              color: colors.onSurfaceVariant,
            ),
          ),
          if (item.isVideo)
            Center(
                child: CircleAvatar(
              radius: large ? 20 : 12,
              backgroundColor: Colors.black54,
              child: Icon(Icons.play_arrow_rounded,
                  color: Colors.white, size: large ? 30 : 18),
            )),
        ],
      );
    }
    final (icon, color) = switch (item) {
      FbResource(isPdf: true) => (Icons.picture_as_pdf_rounded, colors.error),
      FbResource(isAudio: true) => (Icons.audio_file_rounded, colors.tertiary),
      FbResource(isText: true) => (Icons.description_rounded, colors.primary),
      _ => (Icons.insert_drive_file_rounded, colors.onSurfaceVariant),
    };
    return Icon(icon, color: color, size: large ? 68 : 40);
  }
}

/// The folder tab and paper match the mascot's hair clip.
class _FolderPainter extends CustomPainter {
  const _FolderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48);
    final back = Path()
      ..moveTo(2, 12)
      ..quadraticBezierTo(2, 6, 8, 6)
      ..lineTo(18, 6)
      ..quadraticBezierTo(20, 6, 22, 8)
      ..lineTo(25, 11)
      ..lineTo(39, 11)
      ..quadraticBezierTo(44, 11, 44, 16)
      ..lineTo(42, 37)
      ..lineTo(4, 37)
      ..close();
    canvas.drawPath(back, Paint()..color = const Color(0xff2179ca));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(7, 14, 34, 20), const Radius.circular(3)),
      Paint()..color = const Color(0xfffff7e9),
    );
    final flap = Path()
      ..moveTo(3, 36)
      ..lineTo(5, 23)
      ..quadraticBezierTo(6, 18, 11, 18)
      ..lineTo(41, 18)
      ..quadraticBezierTo(47, 18, 46, 24)
      ..lineTo(44, 37)
      ..quadraticBezierTo(43, 42, 38, 42)
      ..lineTo(8, 42)
      ..quadraticBezierTo(2, 42, 3, 36);
    canvas.drawPath(flap, Paint()..color = const Color(0xff50a8f6));
  }

  @override
  bool shouldRepaint(_FolderPainter oldDelegate) => false;
}

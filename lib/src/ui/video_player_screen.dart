import 'dart:async';
import 'dart:io';

import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../api/media_transport.dart';
import '../api/opencloud_client.dart';
import '../api/models.dart';
import 'error_display.dart';
import 'file_details_sheet.dart';
import 'item_actions.dart';

/// Streams a video from the server (Range-enabled download endpoint) with native
/// controls. Auth is passed via the `Authorization: Bearer` HTTP header.
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.url,
    required this.headers,
    required this.title,
    this.resource,
    this.client,
    this.actions,
    this.onChanged,
  });

  final Uri url;
  final Map<String, String> headers;
  final String title;

  /// The file behind this stream; when supplied (together with [client]) an
  /// "Info" action exposes its [FileDetailsSheet].
  final FbResource? resource;
  final FileBrowserClient? client;

  /// The shared per-item flows; when supplied (together with [resource]) the
  /// app bar carries the full [ItemActionsMenu].
  final ItemActions? actions;

  /// Invoked after a rename/delete here changed the server, so the screen
  /// beneath (the browser) can refresh its listing.
  final VoidCallback? onChanged;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  VideoPlayerController? _video;
  VideoStream? _stream;
  ChewieController? _chewie;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final headers = widget.client?.authHeaders ?? widget.headers;
      if (Platform.isAndroid) {
        final client = widget.client;
        final stream = await VideoStream.open(widget.url, headers,
            freshHeaders: client is OpenCloudClient && client.oidcUserId != null
                ? client.freshHeaders
                : null,
            onSessionExpired: widget.client?.isOpenCloud == true
                ? widget.client?.onSessionExpired
                : null);
        if (!mounted) {
          await stream.close();
          return;
        }
        _stream = stream;
      }
      final video = VideoPlayerController.networkUrl(
        _stream?.url ?? widget.url,
        httpHeaders: _stream == null ? headers : const {},
      );
      _video = video;
      await video.initialize();
      if (!mounted) return;
      setState(() {
        _chewie = ChewieController(
          videoPlayerController: video,
          autoPlay: true,
          looping: false,
          aspectRatio: video.value.aspectRatio,
          allowFullScreen: true,
        );
      });
    } catch (_) {
      if (!mounted) return;
      unawaited(_video?.dispose());
      _video = null;
      unawaited(_stream?.close());
      _stream = null;
      setState(() => _error = 'Check your connection and download permission.');
    }
  }

  @override
  void dispose() {
    _chewie?.dispose();
    _video?.dispose();
    unawaited(_stream?.close());
    super.dispose();
  }

  /// The playing file was renamed or deleted: the stream URL is now stale, so
  /// notify the browser and close. Invoked after an async flow, hence the
  /// mounted guard.
  void _closeAfterChange() {
    widget.onChanged?.call();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title,
            style: const TextStyle(color: Colors.white),
            overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.resource != null && widget.client != null)
            IconButton(
              icon: const Icon(Icons.info_outline),
              tooltip: loc.actionDetails,
              onPressed: () => FileDetailsSheet.show(
                context,
                resource: widget.resource!,
                client: widget.client!,
              ),
            ),
          if (widget.resource != null && widget.actions != null)
            ItemActionsMenu(
              actions: widget.actions!,
              resource: widget.resource!,
              onRenamed: _closeAfterChange,
              onDeleted: _closeAfterChange,
            ),
        ],
      ),
      body: Center(
        child: _error != null
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(loc.videoCouldNotPlay(_error!),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () {
                        setState(() => _error = null);
                        _init();
                      },
                      icon: const Icon(Icons.refresh),
                      label: Text(loc.actionRetry),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => copyErrorToClipboard(
                        loc.videoCouldNotPlay(_error!),
                        ScaffoldMessenger.of(context),
                      ),
                      icon: const Icon(Icons.copy,
                          size: 18, color: Colors.white70),
                      label: Text(loc.actionCopy,
                          style: const TextStyle(color: Colors.white70)),
                    ),
                  ],
                ),
              )
            : _chewie != null
                ? Chewie(controller: _chewie!)
                : const CircularProgressIndicator(),
      ),
    );
  }
}

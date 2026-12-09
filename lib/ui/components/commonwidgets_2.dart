import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/core_bridge.dart';
import '../../ui/components/app_layout.dart';
import '../../ui/theme/design_tokens.dart';
import '../../domain/models.dart';
import '../../ui/components/remote_widgets.dart';
import './commonwidgets_1.dart';

class _CachedCoverImageState extends State<CachedCoverImage> {
  late Future<String> _file;
  int _coverRevision = 0;
  bool _coverFailed = false;
  bool _retryOnFailure = false;
  bool _retryQueued = false;
  String? _failedPath;
  bool _coverListenerAttached = false;

  void _attachCoverListener() {
    if (_coverListenerAttached || !mounted) return;
    _coverListenerAttached = true;
    widget.repository.catalogUpdates.addListener(_metadataChanged);
  }

  @override
  void initState() {
    super.initState();
    _coverRevision = widget.repository.catalogUpdates.coverRevision(
      widget.drama.id,
    );
    // 监听只用于「封面曾经失败 → 后台补到新封面时重试」。滑动时屏幕上
    // 同时有几十张卡片，原来每张一进 initState 就注册全局 catalogUpdates
    // 监听，一次目录更新就会广播到所有卡片。改成只有失败的卡片才订阅。
    _file = widget.repository.cover(widget.drama);
  }

  @override
  void didUpdateWidget(covariant CachedCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      if (_coverListenerAttached) {
        oldWidget.repository.catalogUpdates.removeListener(_metadataChanged);
        widget.repository.catalogUpdates.addListener(_metadataChanged);
      }
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.drama.id != widget.drama.id ||
        oldWidget.drama.cover != widget.drama.cover ||
        oldWidget.drama.source != widget.drama.source) {
      _coverFailed = _retryOnFailure = false;
      _failedPath = null;
      _coverRevision = widget.repository.catalogUpdates.coverRevision(
        widget.drama.id,
      );
      _file = widget.repository.cover(widget.drama);
    }
  }

  void _metadataChanged() {
    final revision = widget.repository.catalogUpdates.coverRevision(
      widget.drama.id,
    );
    if (revision == _coverRevision) return;
    _coverRevision = revision;
    _retryOnFailure = true;
    if (_coverFailed) _queueRetry();
  }

  void _queueRetry() {
    if (_retryQueued || !_retryOnFailure) return;
    _retryQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retryQueued = false;
      if (!mounted || !_retryOnFailure) return;
      _retryOnFailure = false;
      _retry(_failedPath);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    if (_coverListenerAttached) {
      widget.repository.catalogUpdates.removeListener(_metadataChanged);
    }
    super.dispose();
  }

  Future<void> _retry(String? path) async {
    if (path != null) {
      await ResizeImage.resizeIfNeeded(
        440,
        null,
        FileImage(File(path)),
      ).evict();
    }
    if (mounted) {
      setState(() {
        _coverFailed = _retryOnFailure = false;
        _failedPath = null;
        _file = widget.repository.cover(
          widget.repository.catalogUpdates.current(widget.drama),
          force: true,
        );
      });
    }
  }

  Widget _failed(String? path, [Object? error]) {
    _coverFailed = true;
    _failedPath = path;
    _attachCoverListener();
    final code = error is AppFailure ? error.code : '';
    final missing = code == 'missing_cover';
    if (!missing && _retryOnFailure) _queueRetry();
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: missing
          ? Icon(
              Icons.image_not_supported_outlined,
              color: color,
              size: 20,
            )
          : IconButton(
              tooltip: '重试海报',
              onPressed: () => _retry(path),
              icon: Icon(Icons.refresh_rounded, color: color),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _file,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return widget.placeholder;
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return _failed(null, snapshot.error);
      }
      return Image.file(
        File(snapshot.data!),
        fit: BoxFit.cover,
        cacheWidth: widget.cacheWidth ?? 440,
        excludeFromSemantics: true,
        errorBuilder: (_, error, stack) => _failed(snapshot.data),
      );
    },
  );
}

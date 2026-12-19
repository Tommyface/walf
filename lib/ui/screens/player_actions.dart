part of 'player_screen.dart';

extension PlayerScreenActions on _PlayerScreenState {
  /// 取「接下来」的两集：当前集之后的第 1、2 集。
  ///
  /// 不做「跳到最后一集」之类的智能推荐——连续观看就是按顺序，
  /// 跳集反而打断。当前集已到末尾时自然变短，不循环。
  List<UpNextItem> _upNextItems() {
    final episodes = widget.detail.episodes;
    final sourceLabel = _sourceLabel;
    final result = <UpNextItem>[];
    for (var offset = 1; offset <= 2; offset++) {
      final index = _index + offset;
      if (index >= episodes.length) break;
      final episode = episodes[index];
      result.add(
        UpNextItem(
          index: index,
          number: episode.number,
          title: episode.title,
          sourceLabel: sourceLabel,
        ),
      );
    }
    return result;
  }

  Future<void> _play(
    int index, {
    double position = 0,
    PlaybackRecoveryAction? recoveryAction,
    bool playWhenReady = true,
    PlaybackPlan? handoffPlan,
    bool showControlsOnReady = true,
  }) async {
    if (_closed ||
        widget.store.profileEpoch != _profileEpoch ||
        index < 0 ||
        index >= widget.detail.episodes.length) {
      return;
    }
    _interactions.cancel();
    if (widget.handoff != null &&
        handoffPlan == null &&
        recoveryAction == null) {
      _handoffOwned = false;
      widget.handoff?.fail('接收端已更换播放内容');
    }
    if (index != _index) _forceOnline = false;
    final warmed =
        handoffPlan ??
        (recoveryAction == null && _preloadEnabled && !widget.localOnly
            ? _preloader.take(
                widget.detail.drama,
                widget.detail.episodes[index],
                quality: _requestedQuality,
                online: _forceOnline,
              )
            : null);
    _preloader.clear();
    final ticket = ++_generation;
    _enhancement.suspend();
    _seekSequence++;
    _danmaku.setPlan(null);
    _acceptErrors = false;
    _pendingError = false;
    _errorTimer?.cancel();
    _health.reset();
    if (recoveryAction == null) {
      _recovery.reset();
      _playIntent = playWhenReady;
    }
    _resumePosition = position;
    _showControlsOnPlaybackReady = showControlsOnReady;
    _index = index;
    _sessionOps.beginOpen(
      switch (recoveryAction) {
        PlaybackRecoveryAction.alternative => '正在切换备用线路',
        PlaybackRecoveryAction.refresh => '正在重新获取播放地址',
        _ => '正在准备播放',
      },
    );
    appContainer.read(lanProvider)?.detachPlayback(_lanIdentity);
    _lanIdentity = Object();
    _attachLanPlayback();
    PlaybackPlan? prepared;
    PlaybackPlan? retained;
    bool installed = false;
    try {
      await _serialize(() async {
        if (_closed || ticket != _generation) {
          return;
        }
        await _saveProgress(flush: true);
        await _enhancement.beforeMedia();
        if (_closed || ticket != _generation) return;
        _openedIndex = -1;
        await _player.stop();
        final previous = _plan;
        _plan = null;
        if (recoveryAction == PlaybackRecoveryAction.alternative) {
          retained = previous;
        } else if (previous != null) {
          await widget.repository.release(previous.session);
        }
      });
      if (_closed || ticket != _generation) {
        return;
      }
      prepared = retained != null
          ? await _loader.fallback(retained!)
          : warmed != null
          ? await _loader.use(warmed)
          : await _loader.load(
              widget.detail.drama,
              widget.detail.episodes[index],
              quality: _requestedQuality,
              localOnly: widget.localOnly,
              online: _forceOnline,
            );
      if (prepared == null) {
        return;
      }
      final plan = prepared;
      await _serialize(() async {
        if (_closed || ticket != _generation) {
          await widget.repository.release(plan.session);
          return;
        }
        if (plan.url.isEmpty) {
          throw AppFailure('站源未返回播放地址，请重试', severity: FailureSeverity.retryable);
        }
        // CENC-AES-CTR 的 MP4：Android Exo 路径不消费 decryptionKey，先用
        // ffmpeg-kit 的 -decryption_key 预解密到本地缓存再按本地文件播。
        final playable = await CencMediaCache.prepare(
          plan,
          cacheKey:
              '${widget.detail.drama.id}|${widget.detail.episodes[index].number}|${plan.quality}',
        );
        if (_closed || ticket != _generation) {
          await widget.repository.release(plan.session);
          return;
        }
        if (_television) await _player.applyTelevisionProfile();
        await _player.applyNetworkOptions(playable);
        _plan = playable;
        installed = true;
        _acceptErrors = true;
        DiaryService.add('[Play] 调用 _player.open: url=${playable.url}, headers=${playable.headers.keys.toList()}');
        await _player.load(
          playable,
          start: position > 0
              ? Duration(milliseconds: (position * 1000).round())
              : Duration.zero,
          play: _foreground && _playIntent,
        );
        if (_closed || ticket != _generation) {
          return;
        }
        _openedIndex = index;
        _enhancement.mediaReady();
        _attachLanPlayback();
        _health.reset();
        await _interactions.applySpeed();
        // 记录首帧耗时，给 HUD 显示「当前源响应」用。
        final opened = DateTime.now().difference(_openStartedAt).inMilliseconds;
        if (mounted && !_closed && ticket == _generation) {
          _sessionOps.firstFrame(opened);
          _danmaku.setPlan(plan);
          _syncDanmaku();
          _acknowledgeHandoff();
          _menuRevision.value++;
        }
      });
    } catch (error) {
      DiaryService.add('[Play] 捕获播放流程错误: $error');
      final diagnosis = await _diagnosePlaybackSource();
      if (!_closed && mounted && ticket == _generation) {
        if (prepared != null && identical(_plan, prepared)) {
          _acceptErrors = true;
          _queueRecovery();
        } else {
          if (prepared != null) {
            await widget.repository.release(prepared.session);
          }
          if (mounted && !_closed && ticket == _generation) {
            final message = error is AppFailure
                ? error.message
                : diagnosis != null
                ? '无法播放这一集：$diagnosis'
                : '无法播放这一集，请重试或换一集。';
            _sessionOps.fail(
              message: message,
              localFailure:
                  (error is AppFailure && error.code == 'local_media') ||
                  (widget.localOnly && !_forceOnline),
            );
            widget.handoff?.fail(message);
            widget.onPlaybackFailed?.call(message);
          }
        }
      } else if (prepared != null && !installed) {
        await widget.repository.release(prepared.session);
      }
    } finally {
      if (warmed != null && !installed) {
        await widget.repository.release(warmed.session);
      }
      if (retained != null) {
        await widget.repository.release(retained!.session);
      }
    }
  }

  Future<void> _crossSource() async {
    final picked = await showSourceSheet(
      context,
      repository: widget.repository,
      drama: widget.detail.drama,
    );
    if (picked == null || !mounted) return;
    final current = widget.detail.drama;
    if (picked.id == current.id) return;
    final switched = Drama(
      id: picked.id,
      source: picked.source,
      sourceId: picked.sourceId,
      title: current.title.isEmpty ? picked.title : current.title,
      description: current.description,
      cover: picked.cover.isEmpty ? current.cover : picked.cover,
      episodes: picked.episodes,
      category: current.category,
      vip: picked.vipStatus,
      tags: current.tags,
    );
    await saveUserChange(context, () => widget.store.refreshDrama(switched));
    if (!mounted) return;
    // 换源后要先拉新源的分集，不能拿空列表进播放器。
    DramaDetail fresh;
    try {
      fresh = await widget.repository.detail(switched);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('换源后拉取分集失败：$error')));
      return;
    }
    if (!mounted) return;
    if (fresh.episodes.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该站源暂时没有可播放的分集')));
      return;
    }
    Navigator.of(context).pushReplacement(
      WeftPageRoute<void>(
        builder: (_) => PlayerScreen(
          detail: DramaDetail(switched, fresh.episodes, warning: fresh.warning),
          initialIndex: 0,
          initialPosition: 0,
          repository: widget.repository,
          store: widget.store,
        ),
      ),
    );
  }

  Future<void> _switchOnline() async {
    _forceOnline = true;
    await _retry();
  }

  Future<void> _retry({int? quality}) async {
    final position = _currentPosition;
    if (quality != null) {
      _sessionOps.patch(requestedQuality: quality);
    }
    await _play(
      _index,
      position: position,
      playWhenReady: quality == null || _error != null || _player.state.playing,
    );
  }

  Future<void> _rotate() async {
    if (_rotating || _television) {
      return;
    }
    final fullscreen = !_showFullscreen;
    final previous = _fullscreen;
    final previousSuppressed = _automaticFullscreenSuppressed;
    _interactions.cancel();
    _rotating = true;
    _sessionOps.patch(fullscreen: fullscreen);
    _automaticFullscreenSuppressed = !fullscreen;
    try {
      if (Platform.isWindows) {
        await windowManager.setFullScreen(fullscreen);
      } else if (_mobile) {
        await (_orientationController?.setPlayback(
              this,
              fullscreen: fullscreen,
              aspectRatio: _aspectRatio,
            ) ??
            SystemChrome.setPreferredOrientations(
              AppOrientationController.orientations(
                television: _television,
                fullscreen: fullscreen,
                aspectRatio: _aspectRatio,
              ),
            ));
      }
    } catch (error, stackTrace) {
      DiaryService.add('[Player] 全屏切换失败: $error\n$stackTrace');
      if (mounted && !_closed) {
        _sessionOps.patch(fullscreen: previous);
        _automaticFullscreenSuppressed = previousSuppressed;
        _notice('无法切换全屏，请重试');
      }
    } finally {
      _rotating = false;
      if (mounted && !_closed) _scheduleSystemUi();
    }
  }

  Future<void> _setPreferences(PlaybackPreferences preferences) async {
    if (_closed || widget.store.profileEpoch != _profileEpoch) {
      throw StateError('当前用户已变更');
    }
    _interactions.cancel();
    final nextPreferences = preferences.copyWith(
      autoAdvance: true,
      preload: true,
    );
    await widget.store.setPlaybackPreferences(nextPreferences);
    if (!mounted || _closed || widget.store.profileEpoch != _profileEpoch)
      return;
    final qualityChanged = nextPreferences.quality != _requestedQuality;
    _enhancement.setPreferences(nextPreferences.enhancement);
    _sessionOps.patch(
      speed: nextPreferences.speed,
      requestedQuality: nextPreferences.quality,
      autoAdvance: true,
      danmakuEnabled: nextPreferences.danmaku,
      preloadEnabled: true,
    );
    _danmaku.setEnabled(_danmakuEnabled);
    _syncDanmaku();
    if (qualityChanged) _preloader.clear();
    _syncPreload();
    _menuRevision.value++;
    await _interactions.applySpeed();
    if (qualityChanged && _plan?.local != true) {
      await _retry(quality: nextPreferences.quality);
    }
  }

  Future<void> _toggleFavorite() async {
    try {
      await widget.store.toggleFavorite(widget.detail.drama);
      if (mounted && !_closed) _sessionOps.touch();
    } catch (error, stackTrace) {
      DiaryService.add('[Player] 追剧记录保存失败: $error\n$stackTrace');
      _notice('追剧记录未能保存，请检查存储空间后重试');
    }
  }

  Future<void> _toggleDanmaku() async {
    if (widget.detail.drama.source != 'hongguo') return;
    try {
      await _setPreferences(_preferences.copyWith(danmaku: !_danmakuEnabled));
    } catch (error, stackTrace) {
      DiaryService.add('[Player] 弹幕偏好保存失败: $error\n$stackTrace');
      _notice('弹幕偏好未能保存，请重试');
    }
  }

  Future<void> _retryDanmakuFromControls() async {
    try {
      _danmaku.retry();
      _menuRevision.value++;
    } catch (error, stackTrace) {
      DiaryService.add('[Player] 弹幕重试失败: $error\n$stackTrace');
      _notice('弹幕重试失败，请稍后再试');
    }
  }

  Future<void> _submitDownloadSelection(DownloadSelection selection) async {
    if (!widget.repository.supportsDownloads ||
        !widget.store.canDownload ||
        widget.store.profileEpoch != _profileEpoch ||
        widget.mediaId != null) {
      return;
    }
    final added = await widget.repository.enqueueDownloads(
      widget.detail,
      selection.episodes,
      quality: selection.quality,
    );
    if (!mounted || _closed) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(added == 0 ? '所选集数已在下载列表中' : '已加入 $added 集，已有任务自动跳过'),
        action: SnackBarAction(
          label: '查看',
          onPressed: () {
            Navigator.of(context).push(
              WeftPageRoute<void>(
                builder: (_) => DownloadsScreen(
                  repository: widget.repository,
                  store: widget.store,
                ),
              ),
            );
          },
        ),
      ),
    );
  }


  Future<void> _televisionEpisodes(BuildContext context) async {
    if (_panelOpen || _closed) return;
    _sessionOps.patch(panelOpen: true);
    int? index;
    try {
      index = await showDialog<int>(
        context: context,
        builder: (_) => Theme(
          data: televisionTheme(AppTheme.dark),
          child: TelevisionEpisodeDialog(
            episodes: widget.detail.episodes,
            currentIndex: _index,
          ),
        ),
      );
    } finally {
      if (mounted && !_closed) _sessionOps.patch(panelOpen: false);
    }
    if (index != null && mounted && !_closed && index != _index) {
      await _play(index);
    }
  }

  Future<void> _televisionSettings(BuildContext context) async {
    if (_panelOpen || _closed) return;
    _sessionOps.patch(panelOpen: true);
    TelevisionPlaybackSetting? selection;
    try {
      selection = await showDialog<TelevisionPlaybackSetting>(
        context: context,
        builder: (menuContext) => AnimatedBuilder(
          animation: Listenable.merge([_danmaku, _preloader]),
          builder: (_, _) => Theme(
            data: televisionTheme(AppTheme.dark),
            child: TelevisionSettingsDialog(
              speed: _speed,
              quality: _requestedQuality,
              qualities: _plan?.qualities ?? [],
              favorite: widget.store.isFavorite(widget.detail.drama.id),
              onFavorite: _toggleFavorite,
              autoAdvance: _autoAdvance,
              danmaku: _danmakuEnabled,
              showDanmaku: widget.detail.drama.source == 'hongguo',
              danmakuStatus: _danmaku.status,
              onRetryDanmaku: _danmaku.canRetry ? _danmaku.retry : null,
              preload: _preloadEnabled,
              preloadStatus: _preloader.status,
              enhancement: _enhancementForUi,
              onCompareEnhancement: () {
                unawaited(_enhancement.toggleCompare());
                Navigator.pop(menuContext);
              },
            ),
          ),
        ),
      );
    } finally {
      if (mounted && !_closed) _sessionOps.patch(panelOpen: false);
    }
    if (selection == null || !mounted || _closed) return;
    try {
      await _setPreferences(
        _preferences.copyWith(
          speed: selection.speed,
          quality: selection.quality,
          autoAdvance: true,
          danmaku: selection.danmaku,
          preload: true,
          enhancement: selection.enhancement,
        ),
      );
    } catch (error, stackTrace) {
      DiaryService.add('[Player] 播放偏好保存失败: $error\n$stackTrace');
      _notice('播放偏好未能保存，请重试');
    }
  }
}

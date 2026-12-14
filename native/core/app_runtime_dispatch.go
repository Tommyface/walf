package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

func nativeDispatch(input nativeInput) (any, error) {
	if err := nativeAuthorizeInput(input); err != nil {
		return nil, err
	}
	if input.Action == "initialize" {
		var initErr error
		// 初始化期间持有全局锁：newNativeEngine 内部任何 panic 都会让
		// 这把锁永久不释放，整个应用从此卡死在第一次请求上。用 defer
		// 兜住，panic 继续向上抛给 NativeRequest 的 recover 处理。
		nativeState.Lock()
		func() {
			defer nativeState.Unlock()
			if nativeState.engine != nil {
				return
			}
			engine, err := newNativeEngine(input.Directory)
			if err != nil {
				initErr = err
				return
			}
			nativeState.engine = engine
		}()
		if initErr != nil {
			return nil, initErr
		}
		return map[string]any{"version": "0.2.17", "standalone": true, "allSources": true}, nil
	}
	nativeState.Lock()
	engine := nativeState.engine
	nativeState.Unlock()
	if engine == nil {
		return nil, errors.New("应用核心尚未就绪，请重新打开应用")
	}
	duration := 60 * time.Second
	if input.Action == "moveDownloads" {
		duration = 10 * time.Minute
	} else if input.Action == "danmaku" {
		duration = 10 * time.Second
	} else if input.Action == "preload" {
		duration = 15 * time.Second
	}
	ctx, cancel := context.WithTimeout(context.Background(), duration)
	defer cancel()
	if input.Action == "danmaku" || input.Action == "preload" || input.Action == "prepareHandoff" || input.Session != "" && (input.Action == "catalog" || input.Action == "categories" || input.Action == "suggestions" || input.Action == "recommendations" || input.Action == "metadata" || input.Action == "aggregate") {
		work, finish, err := engine.beginRead(ctx, input)
		if err != nil {
			return nil, err
		}
		defer finish()
		ctx = work
	}
	switch input.Action {
	case "lan":
		return engine.nativeLAN(ctx, input.Command, input.LAN)
	case "registerCustomSources":
		configs, err := decodeCustomSources(input.CustomSources)
		if err != nil {
			return nil, fmt.Errorf("站源配置解析失败: %w", err)
		}
		count, rejected := engine.downloader.customSources.replace(configs)
		return map[string]any{
			"count":    count,
			"rejected": rejected,
			"sources":  engine.downloader.customSources.list(),
		}, nil
	case "listCustomSources":
		return map[string]any{"sources": engine.downloader.customSources.list()}, nil
	case "updateSystemProxy":
		return true, engine.updateSystemProxy(input.SystemProxy)
	case "resourceSettings":
		return engine.resourceSettings(), nil
	case "saveResourceSettings":
		return engine.saveResourceSettings(input.Settings)
	case "controlDownloadBatch":
		return engine.downloads.controlBatchExpected(ctx, input.JobIDs, input.Command, input.ExpectedVersions)
	case "preload":
		return engine.nativePreload(ctx, input)
	case "prepareHandoff":
		return engine.nativeResolve(ctx, input)
	case "danmaku":
		return engine.nativeDanmaku(ctx, input)
	case "cancelRead":
		engine.cancelRead(input)
		return true, nil
	// 发现门面（S6）：推荐 / 榜单 / 搜索建议，都是「发现内容」的入口。
	case "ranking":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "recommend":
			return engine.nativeRecommendations(ctx, input)
		case "recommendcached":
			return engine.cachedRecommendations(input.Category)
		case "boards":
			boards := []rankingBoard{}
			for _, board := range rankingBoards {
				// 退役内置源与无榜单实现能力的源都不下发，避免点了没内容。
				if isRetiredSource(board.Source) || !nativeSourceAvailable(board.Source) ||
					!nativeRankingBoardSupported(board) {
					continue
				}
				boards = append(boards, board)
			}
			boards = engine.cachedModuleRankingBoards(boards)
			return map[string]any{"items": boards}, nil
		case "page", "":
			return engine.nativeRanking(ctx, input)
		case "suggest":
			items, err := engine.suggestions(ctx, input.Query)
			return map[string]any{"items": items}, err
		default:
			return nil, errors.New("发现操作无效")
		}
	case "recommendations":
		return engine.nativeRecommendations(ctx, input)
	case "cachedRecommendations":
		return engine.cachedRecommendations(input.Category)
	case "rankingBoards":
		boards := []rankingBoard{}
		for _, board := range rankingBoards {
			// 退役内置源与无榜单实现能力的源都不下发，避免点了没内容。
			if isRetiredSource(board.Source) || !nativeSourceAvailable(board.Source) ||
				!nativeRankingBoardSupported(board) {
				continue
			}
			boards = append(boards, board)
		}
		boards = engine.cachedModuleRankingBoards(boards)
		return map[string]any{"items": boards}, nil
	case "rankings":
		return engine.nativeRanking(ctx, input)
	case "suggestions":
		items, err := engine.suggestions(ctx, input.Query)
		return map[string]any{"items": items}, err
	case "downloadDirectory":
		engine.downloads.mu.Lock()
		root := engine.downloads.root
		engine.downloads.mu.Unlock()
		return map[string]string{"directory": root}, nil
	case "storage":
		return engine.storage()
	case "moveDownloads":
		return true, engine.moveDownloads(ctx, input.Directory)
	case "workLease":
		count, err := engine.workLease(input.JobID, input.Command)
		return map[string]int{"count": count}, err
	case "downloads":
		jobs, err := engine.downloads.snapshot()
		return map[string]any{"jobs": jobs}, err
	// ---- 下载门面（S6）----
	// 六个下载动作合进一个入口。旧 case 保留兼容已发布前端。
	case "download":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "list", "":
			jobs, err := engine.downloads.snapshot()
			return map[string]any{"jobs": jobs}, err
		case "enqueue":
			added, err := engine.downloads.enqueueContext(ctx, input)
			return map[string]int{"added": added}, err
		case "control":
			return true, engine.downloads.control(input.JobID, input.Command)
		case "batch":
			return engine.downloads.controlBatchExpected(
				ctx, input.JobIDs, input.Command, input.ExpectedVersions,
			)
		case "move":
			return true, engine.moveDownloads(ctx, input.Directory)
		case "directory":
			engine.downloads.mu.Lock()
			root := engine.downloads.root
			engine.downloads.mu.Unlock()
			return map[string]any{"directory": root}, nil
		default:
			return nil, errors.New("下载操作无效")
		}
	case "enqueueDownloads":
		added, err := engine.downloads.enqueueContext(ctx, input)
		return map[string]int{"added": added}, err
	case "controlDownloads":
		return true, engine.downloads.control(input.JobID, input.Command)
	case "localPlayback":
		plan, _, err := engine.downloads.localPlan(input.Drama.ID, input.Index)
		return plan, err
	case "catalog":
		return engine.nativeCatalog(ctx, input)
	// ---- 目录缓存门面（S6）----
	// 五个缓存/快照动作合进一个入口。旧 case 保留兼容已发布前端。
	case "catalogCache":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "get":
			if !validNativeCategory(canonicalProviderSource(input.Source), input.Category) {
				return nil, errors.New("内容分类无效")
			}
			return engine.nativeCached(nativeCatalogKey(input.Source, input.Category)), nil
		case "many":
			return engine.cachedMany(input.Sources), nil
		case "info":
			return engine.nativeCatalogSnapshotInfo(ctx)
		case "flush":
			// flushCatalogSave 内部已持有 engine.mu，这里不能再加一次锁：
			// 普通 Mutex 同 goroutine 重入会自锁死，整个核心从此无法响应。
			if err := engine.flushCatalogSave(); err != nil {
				return nil, err
			}
			return map[string]any{"ok": true}, nil
		case "sync":
			return engine.nativeSyncCatalogSnapshot(ctx, input.Sources)
		default:
			return nil, errors.New("目录缓存操作无效")
		}
	case "cachedMany":
		return engine.cachedMany(input.Sources), nil
	case "cached":
		if !validNativeCategory(canonicalProviderSource(input.Source), input.Category) {
			return nil, errors.New("内容分类无效")
		}
		return engine.nativeCached(nativeCatalogKey(input.Source, input.Category)), nil
	case "categories":
		items, err := engine.nativeCategories(ctx, input.Source, input.Force)
		return map[string]any{"items": items}, err
	case "sourceStatus":
		return engine.sourceStatus(input.Source), nil
	case "sourceStatuses":
		return engine.sourceStatuses(input.Sources), nil
	// 站源任务门面（S6）：Stage 为空时保持旧行为（start），
	// 有 Stage 时按状态/任务分发。一个 case 同时兼容新旧前端。
	case "sourceJob":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "", "start":
			return engine.startSourceTask(input.Source, input.Command, input.Drama)
		case "status":
			return engine.sourceStatus(input.Source), nil
		case "statuses":
			return engine.sourceStatuses(input.Sources), nil
		case "cancel":
			return engine.cancelSourceTask(input.Source), nil
		default:
			return nil, errors.New("站源任务操作无效")
		}
	case "cancelSourceJob":
		return engine.cancelSourceTask(input.Source), nil
	// 封面门面（S6）：Stage 为空时保持旧行为（load），
	// stage=prepare 走预载。一个 case 兼容新旧前端。
	case "cover":
		if strings.EqualFold(strings.TrimSpace(input.Stage), "prepare") {
			return engine.prepareCover(ctx, input.Drama)
		}
		return engine.loadCover(ctx, input.Drama, input.Force)
	case "modules":
		return map[string]any{"items": engine.listModules()}, nil
	// ---- 模块门面（S6）----
	// 四个模块管理动作合进一个入口：list / install / installRegistry / remove。
	// 旧 action 保留（modules / installModule / installFromRegistry / removeModule），
	// 双跑一段时间再删——直接切会把已发布版本的前端打死。
	case "module":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "list", "":
			return map[string]any{"items": engine.listModules()}, nil
		case "install":
			status, err := engine.installModule(input.ModulePath)
			return status, err
		case "installregistry":
			status, err := engine.InstallFromRegistry(registryInstallRequest{
				RegistryURL:  input.RegistryURL,
				ModuleID:     input.Source,
				IncludeAdult: input.IncludeAdult,
				Force:        input.Force,
			})
			return status, err
		case "remove":
			return true, engine.removeModule(input.Source)
		case "checkupdates":
			items, err := engine.checkModuleUpdates()
			if err != nil {
				return nil, err
			}
			return map[string]any{"items": items, "enabled": cloudUpdateEnabled()}, nil
		case "applyupdate":
			var candidate moduleUpdateCandidate
			if err := json.Unmarshal(input.UpdateCandidate, &candidate); err != nil {
				return nil, errors.New("更新候选无效")
			}
			return engine.applyModuleUpdate(candidate)
		default:
			return nil, errors.New("模块操作无效")
		}
	case "shadow":
		if input.Command == "list" || input.Source == "" {
			return map[string]any{"modes": shadowModes()}, nil
		}
		setShadowMode(input.Source, input.Command)
		return map[string]any{"source": input.Source, "mode": input.Command, "modes": shadowModes()}, nil
	// 源批量操作门面（S6）：probe / warm 都是「对一组源执行某操作」。
	case "sourceBatch":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "probe":
			items := engine.probeSources(ctx, input.Sources, input.Force)
			return map[string]any{"items": items}, nil
		case "warm":
			items := engine.warmCatalogs(ctx, input.Sources, input.Force)
			return map[string]any{"items": items}, nil
		default:
			return nil, errors.New("源批量操作无效")
		}
	// 诊断门面：只读内存埋点快照，供诊断页展示与用户上报。
	//
	// 不带 source、不联网、不写盘，因此不归入任何源授权分类。
	// 走门面而不是内部动作：ipcInternalActions 已被 TestIPCInternalActionsDoNotGrow
	// 锁在 17 个上限，新功能只能进门面。
	case "diagnostics":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "", "metrics":
			return aggregateDiagnosticSnapshot(), nil
		case "reset":
			// 给「复现一次再对比」用：清空累计值重新观察。
			// 只清埋点，不动熔断状态——熔断自愈有 2 分钟窗口，清掉会掩盖问题。
			resetAggregateMetrics()
			return map[string]any{"ok": true}, nil
		default:
			return nil, errors.New("诊断操作无效")
		}
	case "probeSources":
		items := engine.probeSources(ctx, input.Sources, input.Force)
		return map[string]any{"items": items}, nil
	case "warmCatalogs":
		items := engine.warmCatalogs(ctx, input.Sources, input.Force)
		return map[string]any{"items": items}, nil
	case "installModule":
		status, err := engine.installModule(input.ModulePath)
		return status, err
	case "installFromRegistry":
		status, err := engine.InstallFromRegistry(registryInstallRequest{
			RegistryURL:  input.RegistryURL,
			ModuleID:     input.Source,
			IncludeAdult: input.IncludeAdult,
			Force:        input.Force,
		})
		return status, err
	case "removeModule":
		return true, engine.removeModule(input.Source)
	case "crossSource":
		return engine.nativeCrossSource(ctx, input)
	case "aggregateCatalog":
		return engine.nativeAggregateCatalog(ctx, input)
	case "aggregateCached":
		return engine.nativeAggregateCached(input), nil
	case "aggregateSources":
		return engine.nativeAggregateSources(ctx, input)
	case "catalogSnapshotInfo":
		return engine.nativeCatalogSnapshotInfo(ctx)
	case "select":
		// F3 工具链：声明式选择器解析，走与模块 host.select 相同的实现。
		return handleSelectAction(input.Select)
	case "flushCatalog":
		// 切后台/退出前把防抖窗口里的剧库立刻写掉。
		// flushCatalogSave 内部已持有 engine.mu，这里不能再加一次锁：
		// 普通 Mutex 同 goroutine 重入会自锁死，整个核心从此无法响应。
		err := engine.flushCatalogSave()
		if err != nil {
			return nil, err
		}
		return map[string]any{"ok": true}, nil
	case "syncCatalogSnapshot":
		return engine.nativeSyncCatalogSnapshot(ctx, input.Sources)
	// ---- 门面动作（S6）----
	// 这四个是 Flutter 唯一应该调用的入口：catalog / detail / stream / aggregate。
	// 其余 action 保留但视为内部实现，后续逐步迁走（见 ipc_surface.go 的登记表）。
	case "stream":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "fallback":
			playback, finish, err := engine.nativeBeginPlayback(ctx, input.Sequence)
			if err != nil {
				return nil, err
			}
			defer finish()
			return engine.nativeNextPlayback(playback, input.Session)
		case "cancel":
			engine.nativeCancelPlayback(input.Sequence)
			return true, nil
		case "release":
			engine.nativeReleasePlayback(input.Session)
			return true, nil
		default:
			playback, finish, err := engine.nativeBeginPlayback(ctx, input.Sequence)
			if err != nil {
				return nil, err
			}
			defer finish()
			return engine.nativeResolve(playback, input)
		}
	case "aggregate":
		switch strings.ToLower(strings.TrimSpace(input.Stage)) {
		case "sources":
			return engine.nativeAggregateSources(ctx, input)
		default:
			return engine.nativeAggregateCatalog(ctx, input)
		}
	case "detail":
		if strings.EqualFold(strings.TrimSpace(input.Stage), "metadata") {
			return engine.nativeMetadata(ctx, input.Drama)
		}
		return engine.nativeDetail(ctx, input.Drama)
	case "metadata":
		return engine.nativeMetadata(ctx, input.Drama)
	case "resolve", "fallback":
		playback, finish, err := engine.nativeBeginPlayback(ctx, input.Sequence)
		if err != nil {
			return nil, err
		}
		defer finish()
		if input.Action == "fallback" {
			return engine.nativeNextPlayback(playback, input.Session)
		}
		return engine.nativeResolve(playback, input)
	case "cancelPlayback":
		engine.nativeCancelPlayback(input.Sequence)
		return true, nil
	case "release":
		engine.nativeReleasePlayback(input.Session)
		return true, nil
	default:
		return nil, errors.New("不支持的应用操作")
	}
}

package core

import (
	"context"
	"strings"
)

// extraMetadataFiller 补齐列表页缺失的详情字段，返回站点原始 Drama。
type extraMetadataFiller func(engine *nativeEngine, ctx context.Context, drama nativeDrama, source, id string) (Drama, error)

// extraMetadataTable 取代 nativeExtraMetadata 里的按源 switch。
// 表外源直接返回列表页数据，不联网。
var extraMetadataTable = map[string]extraMetadataFiller{
	sourceHuangdou: func(engine *nativeEngine, ctx context.Context, drama nativeDrama, _, id string) (Drama, error) {
		row, err := engine.downloader.huangdouDetail(ctx, id)
		if err != nil {
			return Drama{}, err
		}
		raw := huangdouDramaFromMap(row)
		if raw.Heat != "" || drama.Heat != "" {
			return raw, nil
		}
		var decoded any
		err = newHuangdouAPIClient(engine.downloader).call(ctx, "/drama/list", map[string]any{
			"keywords": firstNonEmpty(raw.Title, drama.Title), "page": "1", "page_size": "50",
		}, &decoded)
		if err != nil {
			return Drama{}, err
		}
		for _, candidate := range huangdouList(decoded) {
			if strings.TrimPrefix(mapString(candidate, "id", "drama_id"), "rp_") == id {
				raw = mergeDramaMetadata(huangdouDramaFromMap(candidate), raw)
				break
			}
		}
		return raw, nil
	},
}

package core

// 遗留封面修复已下沉到 manifest（legacyCover）。原实现硬编码了
// pic.zdmhyg.cn / zzzzznnn.lkkwip.cn / sjljsla.lkkwip.cn 三个域名并只对
// cloudfront 源生效——那是站点知识，宿主不该知道。现在由模块自述规则，
// 宿主只做通用拼接；未声明 legacyCover 的源封面地址原样使用。

func repairLegacyCoverURL(drama nativeDrama) string {
	source := drama.Source
	if source == "" {
		source = sourceFromDramaID(drama.ID)
	}
	return repairModuleLegacyCover(source, drama.Cover)
}

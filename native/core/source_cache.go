package core

// legacyVipDropSources 是「旧快照里的 VIP 标记不可信」的源。
// 这些源早期把免费集标成 VIP，迁移数据时清掉标记，避免播放被误拦。
var legacyVipDropSources = map[string]bool{
	sourceHuangdou: true,
}

// shardAppSupplements 声明哪些源需要在分片里额外存一份应用态。
var shardAppSupplements = map[string]func(engine *nativeEngine) *hongguoCatalogState{
	sourceHongguo: func(engine *nativeEngine) *hongguoCatalogState { return engine.hongguoCatalog },
}

package core

// providerBaseURLSpec 描述一个源的基地址：配置项优先，配置为空时用编译期兜底。
type providerBaseURLSpec struct {
	configured func(d *Downloader) string
	fallback   func(source string) string
}

// providerBaseURLTable 取代 providerBaseURL 里的按源 switch。
// 表外源走 legacyCloudFrontBaseURL（黄果 legacy 兼容层的通用入口）。
var providerBaseURLTable = map[string]providerBaseURLSpec{
	sourceHuangguoAI: {
		configured: func(d *Downloader) string { return d.cfg.HuangguoAIURL },
		fallback:   func(string) string { return huangguoAIBaseURL },
	},
	sourceHuangguoVideo: {
		configured: func(d *Downloader) string { return d.cfg.HuangguoVideoURL },
		fallback:   func(string) string { return huangguoVideoBaseURL },
	},
	sourceHuangdou: {
		configured: func(d *Downloader) string { return d.cfg.HuangdouURL },
		fallback:   func(string) string { return huangdouBaseURL },
	},
	sourceYeguo: {
		configured: func(d *Downloader) string { return d.cfg.YeguoURL },
		fallback:   func(string) string { return yeguoBaseURL },
	},
	sourceDSD: {
		configured: func(d *Downloader) string { return d.cfg.DSDURL },
		fallback:   func(string) string { return dsdBaseURL },
	},
	sourceHuangguoMain: {
		configured: func(*Downloader) string { return "" },
		fallback:   func(string) string { return "https://falpius.com" },
	},
	sourceHuangguoSelected: {
		configured: func(*Downloader) string { return "" },
		fallback:   portalOrigin,
	},
	sourceHuangguoWelfare: {
		configured: func(*Downloader) string { return "" },
		fallback:   portalOrigin,
	},
}

// legacyCloudFrontBaseURL 是表外源的兜底基地址（黄果 legacy 兼容层入口）。
const legacyCloudFrontBaseURL = "https://d2pypzndaqisk.cloudfront.net"

// noMirrorFailover 是不做镜像换机重试的源：换机对它们只会放大失败面。
// 空 source 也在其中——地址解析不出来源时不能猜镜像。
var noMirrorFailover = map[string]bool{
	"":            true,
	sourceHuangju: true,
	sourceYeguo:   true,
}

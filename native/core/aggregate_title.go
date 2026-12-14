package core

import "weft/native/aggregate"

// 剧名管线（S3）的实现已搬到 native/aggregate 包，这里只留一层适配。
//
// 分层的理由：聚合算法要能被 200 组用例直接测，也要能被将来的独立进程复用；
// 留在 core 里就得连带下载器、缓存、IPC 一起编译。适配层保留原名，
// 调用点一个都不用改。

const titleMatchThreshold = aggregate.MatchThreshold

func stripTitleNoise(title string) string { return aggregate.StripNoise(title) }

func normalizeTitle(title string) string { return aggregate.Normalize(title) }

func isGenericAggregateTitle(title string) bool { return aggregate.IsGeneric(title) }

func aggregateTitleKey(title string) string { return aggregate.Key(title) }

func titlesMatch(left, right string) bool { return aggregate.Match(left, right) }

func titleVoteCount(left, right string) int { return aggregate.Vote(left, right) }

func bigramDice(left, right string) float64 { return aggregate.BigramDice(left, right) }

func lcsRatio(left, right string) float64 { return aggregate.LCSRatio(left, right) }

func jaroWinkler(left, right string) float64 { return aggregate.JaroWinkler(left, right) }

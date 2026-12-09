part of 'detail_screen.dart';

extension DetailRoutes on _DetailScreenState {
  Widget _routes() {
    final colors = Theme.of(context).colorScheme;
    final sorted = [...widget.switchSources]..sort((a, b) {
      if (a.playable != b.playable) return a.playable ? -1 : 1;
      if (a.episodes != b.episodes) return b.episodes.compareTo(a.episodes);
      if (a.vip != b.vip) return a.vip ? 1 : -1;
      return 0;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.alt_route, size: 16, color: colors.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              '${sorted.length} 条线路有这部剧',
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final route in sorted)
              ActionChip(
                avatar: Icon(
                  route.playable
                      ? Icons.play_circle_outline
                      : Icons.error_outline,
                  size: 16,
                ),
                label: Text(
                  route.vip
                      ? '${SourceSite.byId(route.source).name} · VIP'
                      : route.episodes > 0
                      ? '${SourceSite.byId(route.source).name} · ${route.episodes} 集'
                      : SourceSite.byId(route.source).name,
                ),
                onPressed: () => _switchTo(route),
              ),
          ],
        ),
      ],
    );
  }
}

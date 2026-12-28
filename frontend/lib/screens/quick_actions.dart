import 'package:flutter/material.dart';

/// One everyday task on a home screen's Quick actions.
class QuickAction {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const QuickAction(this.icon, this.label, this.color, this.onTap);
}

/// The everyday tasks, one tap from Home: four to a row (rows grow with the
/// text size, so large system fonts don't overflow).
class QuickActionsGrid extends StatelessWidget {
  final Color accent;
  final List<QuickAction> actions;
  const QuickActionsGrid({super.key, required this.accent, required this.actions});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: accent.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
          child: Icon(Icons.flash_on_rounded, color: accent, size: 20),
        ),
        const SizedBox(width: 10),
        const Flexible(
          child: Text('Quick Actions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF2D3142))),
        ),
      ]),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (_, box) {
        const gap = 10.0;
        final w = (box.maxWidth - gap * 3) / 4;
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final a in actions) SizedBox(width: w, child: _Tile(a)),
        ]);
      }),
    ]);
  }
}

class _Tile extends StatelessWidget {
  final QuickAction a;
  const _Tile(this.a);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: a.color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: a.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: a.color.withValues(alpha: 0.2)),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
              child: Icon(a.icon, color: a.color, size: 22),
            ),
            const SizedBox(height: 6),
            Text(
              a.label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF2D3142), height: 1.15),
            ),
          ]),
        ),
      ),
    );
  }
}

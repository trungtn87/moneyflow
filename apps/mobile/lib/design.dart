import 'package:material_ui/material_ui.dart';

/// Keeps lists and forms readable on unfolded phones and tablets.
class ReadingPane extends StatelessWidget {
  const ReadingPane({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );
}

class LedgerIcon extends StatelessWidget {
  const LedgerIcon(this.icon, {super.key, this.tint});
  final IconData icon;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: tint?.withValues(alpha: 0.12) ?? scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 20, color: tint ?? scheme.onPrimaryContainer),
    );
  }
}

class LedgerCover extends StatelessWidget {
  const LedgerCover({super.key, required this.child});
  final Widget child;
  static const ink = Color(0xff123d31);
  static const mint = Color(0xffd5f2d6);

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(18),
    child: ColoredBox(
      color: ink,
      child: CustomPaint(
        painter: const _CoverLines(),
        child: Padding(padding: const EdgeInsets.all(22), child: child),
      ),
    ),
  );
}

// Offset engraved rings echo the line work on printed financial documents.
class _CoverLines extends CustomPainter {
  const _CoverLines();
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = const Color(0x267fbd94)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final center = Offset(size.width + 10, -size.height * 0.16);
    for (var index = 0; index < 12; index++) {
      canvas.drawOval(
        Rect.fromCenter(
          center: center,
          width: 50 + index * 24,
          height: 45 + index * 18,
        ),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_CoverLines oldDelegate) => false;
}

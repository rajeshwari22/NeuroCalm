import 'package:flutter/material.dart';
import '../utils/app_theme.dart';

/// Custom line graph for PPG and blood-volume signals.
class MonitoringGraph extends StatelessWidget {
  final String title;
  final List<double> values;
  final Color color;

  const MonitoringGraph({
    super.key,
    required this.title,
    required this.values,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 150,
            child: CustomPaint(
              painter: _GraphPainter(values, color),
              size: Size.infinite,
            ),
          ),
          const SizedBox(height: 4),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Older',
                style: TextStyle(fontSize: 10, color: Colors.black45),
              ),
              Text(
                'Latest',
                style: TextStyle(fontSize: 10, color: Colors.black45),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GraphPainter extends CustomPainter {
  final List<double> values;
  final Color color;

  _GraphPainter(this.values, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // Horizontal reference grid.
    final gridPaint = Paint()
      ..color = Colors.grey.withValues(alpha: 0.22)
      ..strokeWidth = 1;

    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        gridPaint,
      );
    }

    if (values.length < 2) {
      final textPainter = TextPainter(
        text: const TextSpan(
          text: 'Waiting for readings...',
          style: TextStyle(
            color: Colors.black45,
            fontSize: 12,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      textPainter.paint(
        canvas,
        Offset(
          (size.width - textPainter.width) / 2,
          (size.height - textPainter.height) / 2,
        ),
      );
      return;
    }

    final validValues = values.where((v) => v.isFinite).toList();

    if (validValues.length < 2) return;

    final low = validValues.reduce((a, b) => a < b ? a : b);
    final high = validValues.reduce((a, b) => a > b ? a : b);
    final range = high - low == 0 ? 1.0 : high - low;

    final path = Path();
    var plotted = 0;

    for (var i = 0; i < values.length; i++) {
      final value = values[i];

      if (!value.isFinite) continue;

      final x = size.width * i / (values.length - 1);
      final normalized = (value - low) / range;
      final y = size.height - normalized * (size.height - 12) - 6;

      if (plotted == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }

      plotted++;
    }

    if (plotted < 2) return;

    // Soft area beneath the signal.
    final fillPath = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: 0.25),
          color.withValues(alpha: 0.01),
        ],
      ).createShader(Offset.zero & size);

    canvas.drawPath(fillPath, fillPaint);

    // Signal line.
    final linePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _GraphPainter oldDelegate) {
    return oldDelegate.values != values || oldDelegate.color != color;
  }
}

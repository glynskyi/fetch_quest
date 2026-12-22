import 'package:material_ui/material_ui.dart';

const background = Color(0xff101014);
const surface = Color(0xff19191f);
const edge = Color(0xff303038);
const muted = Color(0xffadaeb9);
const primary = Color(0xffd5fa5c);
const violet = Color(0xffb5a4ff);
const ink = Color(0xfff7f7fa);

ThemeData frameTheme() {
  const scheme = ColorScheme.dark(
    primary: primary,
    onPrimary: background,
    secondary: violet,
    surface: surface,
    onSurface: ink,
    outline: edge,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    fontFamily: 'Manrope',
    dividerColor: edge,
    splashFactory: NoSplash.splashFactory,
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 350),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

String number(int value) => value.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => '${match[1]},',
);

class FrameLogo extends StatelessWidget {
  const FrameLogo({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CustomPaint(size: Size(36, 34), painter: _Mark()),
      SizedBox(width: 9),
      Text(
        'Framecast',
        style: TextStyle(
          color: ink,
          fontWeight: FontWeight.w800,
          fontSize: 24,
          letterSpacing: -1.1,
        ),
      ),
    ],
  );
}

class _Mark extends CustomPainter {
  const _Mark();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = primary;
    canvas.save();
    canvas.translate(8, 2);
    canvas.skew(-.19, 0);
    for (final (top, width) in [(0.0, 27.0), (11.0, 20.0), (22.0, 10.0)]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, top, width, 8),
          const Radius.circular(2),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Mark oldDelegate) => false;
}

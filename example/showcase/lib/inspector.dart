import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gql/language.dart';
import 'package:ktx/collections.dart' show KtxNumIterable;
import 'package:material_ui/material_ui.dart';

const _white = Color(0xFFF7F7FA);
const _muted = Color(0xFFA6A5B0);
const _border = Color(0xFF32323B);
const _lime = Color(0xFFD5FA5C);
const _lavender = Color(0xFFA496FF);
const _heading = TextStyle(
  color: _white,
  fontSize: 16,
  fontWeight: FontWeight.w700,
);
const _mono = TextStyle(
  color: _white,
  fontFamily: 'monospace',
  fontSize: 13,
  height: 1.55,
);

class QueryInspector extends StatelessWidget {
  const QueryInspector({
    super.key,
    required this.document,
    required this.variables,
    required this.types,
  });

  final String document;
  final Map<String, Object?> variables;
  final Map<String, int> types;

  @override
  Widget build(BuildContext context) {
    final json = jsonEncode(variables);
    final total = types.values.sum;
    return Drawer(
      semanticLabel: 'Query inspector',
      backgroundColor: const Color(0xFF19191F),
      width: 510,
      shape: const RoundedRectangleBorder(side: BorderSide(color: _border)),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
              child: Row(
                children: [
                  const Icon(Icons.code_rounded, color: _lime),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Query inspector',
                      style: _heading.copyWith(fontSize: 20),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close inspector',
                    onPressed: () => Scaffold.of(context).closeEndDrawer(),
                    icon: const Icon(Icons.close_rounded, color: _muted),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: _border),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (total > 0)
                      _ActivityChart(types: types, total: total)
                    else ...[
                      const Text('ActivityUnion', style: _heading),
                      const SizedBox(height: 8),
                      Text(
                        variables['withPulse'] == false
                            ? 'withPulse is false, so @include skipped both activity lists.'
                            : 'No activities in this response.',
                        style: const TextStyle(color: _muted),
                      ),
                    ],
                    const SizedBox(height: 14),
                    const Text(
                      'Fetch Quest reads __typename to choose a Dart subtype. '
                      'The sealed class lets the compiler check that a switch handles every case.',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
                    const Divider(height: 36, color: _border),
                    _CodeBlock(label: 'Variables', source: json, display: json),
                    const SizedBox(height: 12),
                    _CodeBlock(
                      label: 'Query',
                      source: document,
                      display: printNode(parseString(document)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _chartInk = Color(0xFF171440);

LinearGradient _variantGradient(String name) => LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: switch (name) {
    'ListActivity' => const [Color(0xFF00E3BA), Color(0xFF0072FF)],
    'TextActivity' => const [Color(0xFFFF398D), Color(0xFF6524FF)],
    _ => const [Color(0xFFFFC400), Color(0xFFFF622E)],
  },
);

class _ActivityChart extends StatelessWidget {
  const _ActivityChart({required this.types, required this.total});

  final Map<String, int> types;
  final int total;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final side = width * .68;
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF9BEEFF), Color(0xFFE9FFEF), Color(0xFFFFEE96)],
          ),
        ),
        padding: EdgeInsets.all(width * .04),
        child: Column(
          children: [
            Text(
              'ActivityUnion',
              style: TextStyle(
                color: _chartInk,
                fontSize: width * .08,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
              ),
            ),
            SizedBox(height: width * .03),
            CustomPaint(
              painter: _ActivityRing(types, total),
              child: SizedBox.square(
                dimension: side,
                child: Padding(
                  padding: EdgeInsets.all(side * .285),
                  child: FittedBox(child: _ActivityTotal(total)),
                ),
              ),
            ),
            SizedBox(height: width * .04),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 20,
              runSpacing: 6,
              children: [
                for (final entry in types.entries)
                  _Variant(entry.key, entry.value, math.max(14, width * .045)),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _ActivityTotal extends StatelessWidget {
  const _ActivityTotal(this.total);

  final int total;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      children: [
        Text(
          '$total',
          style: const TextStyle(
            color: _chartInk,
            fontSize: 88,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
        Text(
          total == 1 ? 'activity' : 'activities',
          style: const TextStyle(
            color: _chartInk,
            fontSize: 21,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _Variant extends StatelessWidget {
  const _Variant(this.name, this.count, this.size);

  final String name;
  final int count;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: _variantGradient(name),
        ),
        child: SizedBox.square(dimension: size),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          '$name  $count',
          style: TextStyle(
            color: _chartInk,
            fontSize: size,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );
}

class _ActivityRing extends CustomPainter {
  const _ActivityRing(this.types, this.total);

  final Map<String, int> types;
  final int total;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final stroke = size.width * .21;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    var start = -.38 * math.pi;
    for (final entry in types.entries) {
      final sweep = 2 * math.pi * entry.value / total;
      final gap = types.length == 1 ? 0.0 : math.min(.05, sweep / 4);
      paint.shader = _variantGradient(entry.key).createShader(bounds);
      canvas.drawArc(
        bounds.deflate(stroke / 2),
        start + gap / 2,
        sweep - gap,
        false,
        paint,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_ActivityRing oldDelegate) => oldDelegate.types != types;
}

class _CodeBlock extends StatefulWidget {
  const _CodeBlock({
    required this.label,
    required this.source,
    required this.display,
  });

  final String label;
  final String source;
  final String display;

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  Timer? _reset;
  bool? _copied;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    bool copied;
    try {
      // Preserve the exact wire document, including all generated fragments.
      await Clipboard.setData(ClipboardData(text: widget.source));
      copied = true;
    } on PlatformException {
      copied = false;
    }
    if (!mounted) return;
    setState(() => _copied = copied);
    _reset?.cancel();
    _reset = Timer(
      const Duration(seconds: 2),
      () => setState(() => _copied = null),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.label, style: _heading)),
            Semantics(
              liveRegion: true,
              child: IconButton(
                tooltip: switch (_copied) {
                  true => 'Copied',
                  false => 'Copy failed. Select the text to copy manually.',
                  null => 'Copy ${widget.label.toLowerCase()}',
                },
                onPressed: _copy,
                iconSize: 19,
                icon: switch (_copied) {
                  true => const Icon(Icons.check_rounded, color: _lime),
                  false => const Icon(Icons.error_outline, color: _white),
                  null => const Icon(Icons.content_copy_rounded, color: _muted),
                },
              ),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF121216),
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectableText.rich(
            _highlight(widget.display),
            style: _mono,
            cursorColor: _lime,
            textDirection: TextDirection.ltr,
          ),
        ),
      ],
    );
  }
}

final _tokens = RegExp(
  r'"(?:\\.|[^"\\])*"|[$@]\w+|\b(?:query|fragment|on|__typename|[A-Z]\w*|true|false|null|\d+)\b|[(){}\[\]!:,]',
);

TextSpan _highlight(String code) {
  final spans = <TextSpan>[];
  var offset = 0;
  for (final match in _tokens.allMatches(code)) {
    if (match.start > offset) {
      spans.add(TextSpan(text: code.substring(offset, match.start)));
    }
    final token = match[0]!;
    final color = switch (token) {
      'query' || 'fragment' || 'on' || '@include' => _lavender,
      '__typename' => _lime,
      _ when token.startsWith(r'$') || token.startsWith('"') => _lime,
      _ when '(){}[]!:,'.contains(token) => _muted,
      _ => const Color(0xFFB5D9FF),
    };
    spans.add(
      TextSpan(
        text: token,
        style: TextStyle(color: color),
      ),
    );
    offset = match.end;
  }
  spans.add(TextSpan(text: code.substring(offset)));
  return TextSpan(children: spans);
}

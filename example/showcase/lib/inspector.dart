import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:gql/language.dart';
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
                    const Text('ActivityUnion', style: _heading),
                    const SizedBox(height: 8),
                    const Text(
                      'Fetch Quest reads __typename to choose a Dart subtype. '
                      'The sealed class lets the compiler check that a switch handles every case.',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (types.isEmpty)
                      Text(
                        variables['withPulse'] == false
                            ? 'withPulse is false, so @include skipped both activity lists.'
                            : 'No activities in this response.',
                        style: const TextStyle(color: _muted),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in types.entries)
                            _Variant(name: entry.key, count: entry.value),
                        ],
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

class _Variant extends StatelessWidget {
  const _Variant({required this.name, required this.count});

  final String name;
  final int count;

  @override
  Widget build(BuildContext context) {
    final color = switch (name) {
      'ListActivity' => _lime,
      'TextActivity' => _lavender,
      _ => _white,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: .08),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text.rich(
          TextSpan(
            text: '$name  ',
            children: [
              TextSpan(
                text: '$count',
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          style: _mono,
        ),
      ),
    );
  }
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

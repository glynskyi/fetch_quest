// Compare two successful reports produced with --operation-hashes --cache-origins.
// Exit 1 for changes or 2 for an unusable report. Never print raw input.
import 'dart:convert';
import 'dart:io';

void main(List<String> arguments) {
  if (arguments.length != 2) {
    stderr.writeln(
      'Usage: dart run example/compare_operations.dart OLD.json NEW.json',
    );
    exitCode = 64;
    return;
  }
  try {
    final changes = compareOperations(
      jsonDecode(File(arguments.first).readAsStringSync()),
      jsonDecode(File(arguments.last).readAsStringSync()),
    );
    for (final change in changes) {
      stdout.writeln(change);
    }
    if (changes.isNotEmpty) exitCode = 1;
  } on Object {
    stderr.writeln(
      'Expected two complete validation reports with hashes and cache origins.',
    );
    exitCode = 2;
  }
}

typedef _Projection = ({String hash, List<String> keys});

List<String> compareOperations(Object? before, Object? after) {
  final old = _project(before);
  final current = _project(after);
  return [
    for (final name in ({...old.keys, ...current.keys}.toList()..sort()))
      if (!current.containsKey(name))
        'removed $name'
      else if (!old.containsKey(name))
        'added $name'
      else ...[
        if (old[name]!.hash != current[name]!.hash) 'document $name',
        if (old[name]!.keys.join('|') != current[name]!.keys.join('|'))
          'cache $name',
      ],
  ];
}

Map<String, _Projection> _project(Object? report) {
  if (report
      case {
        'version': 1 || 2,
        'status': 'valid',
        'operationHashes': Map<String, dynamic> hashes,
        'summary': {'operationCount': int count},
        'cacheAudit': {'disabledCount': int _, 'keys': List<dynamic> keys},
      }
      when count == hashes.length && count > 0) {
    final output = <String, _Projection>{};
    for (final entry in hashes.entries) {
      final hash = entry.value;
      if (hash is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
        throw const FormatException();
      }
      output[_name(entry.key)] = (hash: hash, keys: []);
    }
    for (final key in keys) {
      for (final op in key['operations'] as List<dynamic>) {
        final selected = output[_name(op['operation'])];
        if (selected == null) throw const FormatException();
        selected.keys.add(
          jsonEncode([
            _name(op['kind']),
            _name(key['type']),
            _name(key['field']),
            _name(key['policy']),
            key['deprecated'] as bool,
            for (final label in const [
              'count',
              'selectedCount',
              'insertedCount',
              'disabledCount',
              'missingCount',
              'conflictCount',
            ])
              op[label] as int,
          ]),
        );
      }
    }
    for (final item in output.values) {
      item.keys.sort();
    }
    return output;
  }
  throw const FormatException();
}

String _name(Object? value) {
  if (value is String && RegExp(r'^[_a-zA-Z][_a-zA-Z0-9]*$').hasMatch(value)) {
    return value;
  }
  throw const FormatException();
}

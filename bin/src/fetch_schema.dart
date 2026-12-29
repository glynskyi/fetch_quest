import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/args.dart';
import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;

import 'introspection_query.dart';

typedef _Json = Map<String, Object?>;

ArgParser fetchSchemaParser() => ArgParser()
  ..addFlag('help', abbr: 'h', negatable: false)
  ..addOption('endpoint')
  ..addOption('output')
  ..addOption('token-env')
  ..addMultiOption('header-env', splitCommas: false)
  ..addOption('timeout-seconds', defaultsTo: '30');

final _variable = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
final _header = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$');
final _printable = RegExp(r'^[ -~]+$');
const _reserved = {
  'accept',
  'accept-encoding',
  'connection',
  'expect',
  'host',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
};

String _environment(String name) {
  if (!_variable.hasMatch(name)) {
    throw const FormatException('Pass an environment variable name.');
  }
  final value = Platform.environment[name];
  if (value == null || value.trim().isEmpty || !_printable.hasMatch(value)) {
    throw const FormatException(
      'An authentication environment variable is missing, empty or invalid.',
    );
  }
  return value;
}

Uri _endpoint(String? value) {
  const invalid = FormatException(
    'Pass --endpoint with an HTTPS URL without credentials, query or fragment. '
    'HTTP is allowed only on loopback.',
  );
  final uri = Uri.tryParse(value ?? '');
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      value!.contains(RegExp(r'[\\\s]'))) {
    throw invalid;
  }
  final local =
      uri.host == 'localhost' ||
      (InternetAddress.tryParse(uri.host)?.isLoopback ?? false);
  if (uri.scheme != 'https' && !(local && uri.scheme == 'http')) {
    throw invalid;
  }
  return uri;
}

final class FetchSchema {
  FetchSchema._(this._uri, this._output, this._timeout, this._headers);

  final Uri _uri;
  final File _output;
  final Duration _timeout;
  final Map<String, String> _headers;

  factory FetchSchema(ArgResults command) {
    final uri = _endpoint(command.option('endpoint'));
    final output = command.option('output');
    if (output == null ||
        !output.toLowerCase().endsWith('.json') ||
        command.rest.isNotEmpty) {
      throw const FormatException(
        'Pass --output with a .json filename and no positional arguments.',
      );
    }
    final seconds = int.tryParse(command.option('timeout-seconds')!, radix: 10);
    if (seconds == null || seconds < 1 || seconds > 300) {
      throw const FormatException('Pass --timeout-seconds from 1 to 300.');
    }
    final headers = <String, String>{};
    if (command.option('token-env') case final name?) {
      final token = _environment(name);
      if (token.contains(' ')) {
        throw const FormatException('The bearer token cannot contain spaces.');
      }
      headers['authorization'] = 'Bearer $token';
    }
    for (final option in command.multiOption('header-env')) {
      final parts = option.split('=');
      final key = parts.first.toLowerCase();
      if (parts.length != 2 ||
          !_header.hasMatch(key) ||
          _reserved.contains(key) ||
          key.startsWith('content-') ||
          headers.containsKey(key)) {
        throw const FormatException(
          'Use --header-env Name=ENV_NAME with a unique, non-reserved header.',
        );
      }
      headers[key] = _environment(parts.last);
    }
    return FetchSchema._(
      uri,
      File(output),
      Duration(seconds: seconds),
      headers,
    );
  }

  Future<void> run(void Function(String) warn) async {
    final previous = _readOutput(_output);
    final client = HttpClient()..connectionTimeout = _timeout;
    if (_uri.scheme == 'http') client.findProxy = (_) => 'DIRECT';
    final String snapshot;
    final warnings = <String>[];
    try {
      final schema = await _download(client).timeout(_timeout);
      // Discard response extensions and any other data returned by a gateway.
      final data = {'__schema': schema};
      snapshot =
          '${const JsonEncoder.withIndent('  ').convert({'data': data})}\n';
      // A server can echo credentials even inside a schema description.
      for (final value in _headers.values) {
        final secret = value.startsWith('Bearer ') ? value.substring(7) : value;
        final encoded = jsonEncode(secret);
        if (snapshot.contains(encoded.substring(1, encoded.length - 1))) {
          throw const _RequestFailure(
            'A header value appears in the schema. Refusing to save it.',
          );
        }
      }
      validateSources(
        schema: snapshot,
        schemaName: 'schema.json',
        documents: const {'check.graphql': 'query Check { __typename }'},
        allowDeprecatedImplementations: true,
        onWarning: warnings.add,
      );
    } on _RequestFailure catch (error) {
      throw FormatException(error.message);
    } on TimeoutException {
      throw const FormatException('Schema download timed out.');
    } on IOException {
      throw const FormatException('Could not connect or read the schema.');
    } catch (_) {
      // Neither transport/parser errors nor server messages are safe to echo.
      throw const FormatException(
        'Invalid introspection response or unsupported schema.',
      );
    } finally {
      client.close(force: true);
    }
    for (final warning in warnings) {
      warn(warning);
    }
    if (snapshot == previous) {
      _checkUnchanged(_output, previous);
      stdout.writeln('Schema snapshot is up to date.');
      return;
    }
    _writeOutput(_output, snapshot, previous);
    stdout.writeln('Saved schema snapshot.');
  }

  Future<_Json> _download(HttpClient client) async {
    final capabilities = await _post(
      client,
      'FetchQuestCapabilities',
      capabilityQuery,
    );
    final query = introspectionQuery(capabilities);
    final data = await _post(client, 'IntrospectionQuery', query);
    return data['__schema'] as _Json;
  }

  Future<_Json> _post(HttpClient client, String name, String query) async {
    final request = await client.postUrl(_uri);
    request.followRedirects = false;
    request.headers.set('content-type', 'application/json');
    request.headers.set(
      'accept',
      'application/graphql-response+json, application/json',
    );
    _headers.forEach(request.headers.set);
    final body = utf8.encode(
      jsonEncode({'operationName': name, 'query': query}),
    );
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    if (response.statusCode != 200) {
      throw _RequestFailure(
        'Schema download failed (HTTP ${response.statusCode}).',
      );
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 32 * 1024 * 1024) {
        throw const _RequestFailure('Introspection response exceeds 32 MiB.');
      }
      bytes.add(chunk);
    }
    final result = jsonDecode(utf8.decode(bytes.takeBytes())) as _Json;
    if (result.containsKey('errors')) {
      throw const _RequestFailure(
        'GraphQL returned errors. Check credentials and introspection access.',
      );
    }
    return result['data'] as _Json;
  }
}

final class _RequestFailure implements Exception {
  const _RequestFailure(this.message);
  final String message;
}

String? _readOutput(File output) {
  final type = FileSystemEntity.typeSync(output.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file) {
    throw const FormatException('Schema output must be a regular file.');
  }
  try {
    final current = output.readAsStringSync();
    importIntrospection(current);
    return current;
  } on FormatException {
    throw const FormatException(
      'Refusing to overwrite a file that is not an introspection snapshot.',
    );
  }
}

void _checkUnchanged(File output, String? previous) {
  if (_readOutput(output) != previous) {
    throw const FormatException('Output changed during schema download.');
  }
}

void _writeOutput(File output, String snapshot, String? previous) {
  output.parent.createSync(recursive: true);
  final staging = output.parent.createTempSync('.fetch_quest-');
  try {
    final temporary = File(p.join(staging.path, 'schema.json'));
    if (previous != null) {
      // Preserve restrictive permissions when refreshing a private snapshot.
      _checkUnchanged(output, previous);
      output.copySync(temporary.path);
    }
    temporary.writeAsStringSync(snapshot, flush: true);
    _checkUnchanged(output, previous);
    temporary.renameSync(output.path);
  } finally {
    staging.deleteSync(recursive: true);
  }
}

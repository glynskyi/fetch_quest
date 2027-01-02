import 'package:gql/ast.dart';
import 'package:ktx/collections.dart' show KtxIterableAssociate;

import '../validation_failure.dart';
import 'diagnostics.dart';
import 'document.dart';
import 'model.dart';
import 'scalars.dart';
import 'schema.dart';
import 'values.dart';

part 'cache_selection.dart';

// Populated only by inspect(). Associate each concrete response field with
// its schema declaration before aliases and conditional nullability hide it.
typedef SelectedField = ({
  String owner,
  FieldDefinitionNode declaration,
  List<InputValueDefinitionNode> arguments,
  List<ArgumentNode> bindings,
});

Program compile(
  String sdl,
  String schemaName,
  Map<String, String> documents, {
  bool includeDocuments = true,
  Map<FieldModel, SelectedField>? selections,
  bool addCacheKeys = false,
  Map<String, List<String>> cacheKeys = const {},
  void Function(CacheSelectionRisk risk)? onCacheRisk,
  void Function(CacheKeyAdvice advice)? onCacheKeyAdvice,
  void Function(CacheObject object)? onCacheObject,
  void Function(CacheKeyUsage usage)? onCacheKeyUsage,
  void Function(CacheKeyCoverage coverage)? onCacheKeyCoverage,
  void Function(CacheKeyCoverage coverage, CacheKeyOrigin origin)?
  onCacheKeyOrigin,
  void Function(String operation, FormatException error)? onOperationError,
  void Function(String operation, String document)? onOperationDocument,
  bool convertedSdl = false,
  Map<String, ScalarMapping> scalars = const {},
  bool allowDeprecatedImplementations = false,
}) {
  final schema = Schema(
    parseSource(sdl, schemaName, convertedSdl: convertedSdl),
    allowDeprecatedImplementations: allowDeprecatedImplementations,
  );
  for (final name in scalars.keys) {
    if (!schema.isCustomScalar(name)) {
      final yaml = scalars.yamlMapping(name);
      fail(
        'Expected a custom scalar declaration for "$name".',
        code: ValidationCode.undeclaredScalar,
        scalar: name,
        path: yaml?.file ?? schemaName,
        convertedSdl: yaml == null && convertedSdl,
        location: yaml?.key,
      );
    }
  }
  final checkKeys = addCacheKeys || onCacheRisk != null;
  final trackCoverage = onCacheKeyCoverage != null || onCacheKeyOrigin != null;
  final trackUsage = onCacheKeyUsage != null || trackCoverage;
  final inspectCache =
      onCacheObject != null ||
      checkKeys ||
      onCacheKeyAdvice != null ||
      trackUsage;
  final cache = inspectCache || cacheKeys.isNotEmpty
      ? _CachePolicy(
          schema,
          cacheKeys,
          add: addCacheKeys,
          checkKeys: checkKeys,
          advise: onCacheKeyAdvice != null,
          trackObjects: onCacheObject != null,
          trackUsage: trackUsage,
          trackCoverage: trackCoverage,
          trackOrigin: onCacheKeyOrigin != null,
        )
      : null;
  // Annotated definitions may precede the directive, input or enum they use.
  final constants = Values.schema(schema);
  for (final (nodes, location) in schema.annotations) {
    constants.directives(nodes, location);
  }
  for (final (:field, :path) in schema.defaults) {
    constants.check(
      field.defaultValue!,
      field.type,
      field.name,
      defaultPath: path,
    );
  }

  final operations = <OperationDefinitionNode>[];
  final fragments = <FragmentDefinitionNode>[];
  for (final path in documents.keys.toList()..sort()) {
    for (final node in parseSource(documents[path]!, path).definitions) {
      switch (node) {
        case OperationDefinitionNode():
          if (node.name == null) {
            fail('Expected a named operation.', path: path);
          }
          operations.add(node);
        case FragmentDefinitionNode():
          fragments.add(node);
        default:
          fail('Expected an operation or fragment definition.', path: path);
      }
    }
  }
  if (operations.isEmpty) fail('Expected at least one named operation.');
  final named = indexByName(operations, (op) => op.name!, 'operation');
  final fragmentMap = indexByName(fragments, (f) => f.name, 'fragment');
  var reachable = _Reachable(schema);
  final usedFragments = <String>{};
  final results = <OperationModel>[];
  ValidationFailure? firstFailure;
  for (final op in named.values) {
    final compiler = _OperationCompiler(
      schema,
      fragmentMap,
      reachable,
      inspectCache ? cache : null,
      selections,
    );
    try {
      results.add(
        compiler.build(op, includeDocuments || onOperationDocument != null),
      );
      usedFragments.addAll(compiler.fragments.keys);
    } on ValidationFailure catch (error) {
      if (onOperationError == null) rethrow;
      // A broken fragment can leave partially built contracts. No models
      // will escape this run, so discard that state before the next check.
      reachable = _Reachable(schema);
      firstFailure ??= error;
      onOperationError(op.name!.value, error);
    }
  }
  // An invalid operation can only partially visit its fragment closure.
  // Never report false unused fragments or emit partial audit results.
  if (firstFailure != null) throw firstFailure;
  for (final fragment in fragments) {
    if (!usedFragments.contains(fragment.name.value)) {
      fail('Unused fragment "${fragment.name.value}".', at: fragment.name);
    }
  }
  if (onCacheObject != null) {
    for (final object in cache!.objects) {
      onCacheObject(object);
    }
  }
  if (onCacheKeyUsage != null) {
    for (final row in cache!.coverage.values) {
      onCacheKeyUsage(row.usage);
    }
  }
  if (onCacheKeyCoverage != null) {
    for (final row in cache!.coverage.values) {
      onCacheKeyCoverage(row);
    }
  }
  if (onCacheKeyOrigin != null) {
    for (final entry in cache!.coverage.entries) {
      final coverage = entry.value;
      final origin = switch (coverage) {
        _ when coverage.usage.policy == 'disabled' => CacheKeyOrigin.disabled,
        _ when coverage.missing => CacheKeyOrigin.missing,
        _ when cache.inserted.contains(entry.key) => CacheKeyOrigin.inserted,
        _ => CacheKeyOrigin.selected,
      };
      onCacheKeyOrigin(coverage, origin);
    }
  }
  if (onOperationDocument != null) {
    for (final result in results) {
      onOperationDocument(result.name, result.document);
    }
  }
  if (onCacheRisk != null) {
    for (final risk in cache!.risks.values) {
      onCacheRisk(risk);
    }
  }
  if (onCacheKeyAdvice != null) {
    for (final advice in cache!.advice.values) {
      onCacheKeyAdvice(advice);
    }
  }
  return Program(
    results,
    reachable.enums,
    reachable.inputs,
    oneOfInputs: schema.oneOfInputs.where(reachable.inputs.containsKey).toSet(),
    fragments: fragments.isEmpty ? null : reachable.contracts,
  );
}

bool _isCondition(DirectiveNode directive) =>
    const {'include', 'skip'}.contains(directive.name.value);

bool _canOmit(DirectiveNode condition) {
  final value = condition.arguments.single.value;
  return value is! BooleanValueNode ||
      value.value != (condition.name.value == 'include');
}

/// Definitions shared by the operations that use them.
final class _Reachable {
  _Reachable(this.schema);
  final Schema schema;
  final contracts = FragmentContracts();
  final contractCosts = <String, int>{};
  final enums = <String, List<String>>{};
  final inputs = <String, List<Parameter>>{};

  void add(TypeNode type) {
    final name = baseType(type);
    if (schema.enums[name] case final values?) enums[name] = values;
    final fields = schema.inputs[name]?.byName;
    if (fields == null || inputs.containsKey(name)) return;
    inputs[name] = [
      for (final field in fields.values)
        (
          name: field.name.value,
          type: field.type,
          defaultValue: field.defaultValue,
        ),
    ];
    for (final field in fields.values) {
      add(field.type);
    }
  }
}

typedef _Field = ({FieldNode node, String owner});
typedef _Source = ({
  SelectionSetNode set,
  String owner,
  bool conditional,
  NameNode at,
});
typedef _Occurrence = ({
  FieldNode node,
  String owner,
  bool conditional,
  Set<String>? applies,
});
typedef _Spread = ({String name, Set<String>? applies});
typedef _Group = ({
  Map<String, List<_Occurrence>> fields,
  List<_Spread> spreads,
});

final class _OperationCompiler {
  _OperationCompiler(
    this.schema,
    this.allFragments,
    this.reachable,
    this.cache,
    this.selections,
  );

  final Map<FieldModel, SelectedField>? selections;

  final _CachePolicy? cache;
  int _cacheCost = 0;
  late final String _operation;
  late final String _kind;

  final _implementations = Map<List<FieldModel>, Set<String>>.identity();

  final Schema schema;
  final Map<String, FragmentDefinitionNode> allFragments;
  final _Reachable reachable;
  final fragments = <String, FragmentDefinitionNode>{};
  final _visiting = <String>{};
  final _validatedFragments = <(String, bool, bool)>{};
  late final Values values;
  int _selectionCount = 0;

  OperationModel build(OperationDefinitionNode op, bool includeDocument) {
    _operation = op.name!.value;
    _kind = op.type.name;
    if (cache?.add == true) {
      for (final key in cache!.reserved) {
        wire.alias(key);
      }
    }
    final root = schema.roots[op.type];
    if (root == null) fail('Missing ${op.type.name} root.', at: op.name);
    final variables = indexByName(
      op.variableDefinitions,
      (v) => v.variable.name,
      'variable',
    );
    values = Values(schema, variables);
    final parameters = <Parameter>[];
    for (final entry in variables.entries) {
      final variable = entry.value;
      schema.checkInput(variable.type, variable.variable.name);
      values.directives(
        variable.directives,
        DirectiveLocation.variableDefinition,
      );
      reachable.add(variable.type);
      final defaultValue = variable.defaultValue?.value;
      if (defaultValue != null) {
        values.check(
          defaultValue,
          variable.type,
          variable.variable.name,
          defaultPath: '${op.name!.value}.\$${entry.key}',
        );
      }
      parameters.add((
        name: entry.key,
        type: variable.type,
        defaultValue: defaultValue,
      ));
    }
    values.directives(op.directives, switch (op.type) {
      OperationType.query => DirectiveLocation.query,
      OperationType.mutation => DirectiveLocation.mutation,
      OperationType.subscription => DirectiveLocation.subscription,
    });
    final subscription = op.type == OperationType.subscription;
    _validate(root, op.selectionSet, 0, subscriptionRoot: subscription);
    final rootSource = (
      set: op.selectionSet,
      owner: root,
      conditional: false,
      at: op.name!,
    );
    final grouped = _collect(root, [rootSource]);
    if (subscription &&
        (grouped.fields.length != 1 ||
            grouped.fields.values.single.first.node.name.value.startsWith(
              '__',
            ))) {
      fail(
        'A subscription requires exactly one non-introspection root field.',
        at: op.name,
      );
    }
    void checkMerges() {
      for (final shapeOnly in const [false, true]) {
        _checkMerges([(op.selectionSet, root)], shapeOnly: shapeOnly);
      }
    }

    checkMerges();
    if (cache != null && !subscription) {
      _checkCache(root, _operation, grouped, [rootSource], root: true);
    }
    // Merging and projection have separate budgets.
    _selectionCount = 0;
    final fields = _project(
      grouped,
      root,
      0,
      path: cache == null ? null : _operation,
    );
    if (cache?.add == true) {
      // Added keys can conflict across otherwise disjoint variants, or
      // through another use of a shared fragment. Check the wire shape too.
      _selectionCount = 0;
      _merged.clear();
      checkMerges();
    }
    for (final entry in variables.entries) {
      if (!values.used.contains(entry.key)) {
        fail(
          'Unused variable "\$${entry.key}".',
          at: entry.value.variable.name,
        );
      }
    }
    if (fragments.isNotEmpty) _linkFragments(reachable.contracts);
    return OperationModel(
      op.name!.value,
      includeDocument ? wire.print(op, fragments.values) : '',
      parameters,
      fields,
      kind: op.type,
    );
  }

  final wire = WireDocument();
  final _definitions = Map<FieldNode, FieldDefinitionNode>.identity();
  final _conditional = Set<SelectionNode>.identity();

  bool _abstract(String name) => switch (schema.types[name]) {
    InterfaceTypeDefinitionNode() || UnionTypeDefinitionNode() => true,
    _ => false,
  };

  // Validate in the declared scope, before projecting into concrete objects.
  // This prevents a field declared on every implementor leaking into an
  // interface where the server would reject it.
  void _validate(
    String parent,
    SelectionSetNode set,
    int depth, {
    bool subscriptionRoot = false,
    bool guarded = false,
  }) {
    if (depth > 128) fail('Selection or fragment nesting exceeds 128.');
    if (set.selections.isEmpty) fail('Empty selection set.');
    for (final node in set.selections) {
      final (location, directives) = switch (node) {
        FieldNode(:final directives) => (DirectiveLocation.field, directives),
        InlineFragmentNode(:final directives) => (
          DirectiveLocation.inlineFragment,
          directives,
        ),
        FragmentSpreadNode(:final directives) => (
          DirectiveLocation.fragmentSpread,
          directives,
        ),
        _ => throw StateError('Unknown selection'),
      };
      final conditions = directives.where(_isCondition);
      if (subscriptionRoot && conditions.isNotEmpty) {
        fail(
          'Conditional directives are invalid at the subscription root.',
          at: conditions.first.name,
        );
      }
      values.directives(directives, location);
      if (conditions.any(_canOmit)) _conditional.add(node);
      final conditional = guarded || _conditional.contains(node);
      switch (node) {
        case FieldNode():
          final name = node.name.value;
          // An injected discriminator must not populate a response key that
          // the caller can omit, even through a guarded spread or merged field.
          if (node.alias != null || name != '__typename' || conditional) {
            wire.alias((node.alias ?? node.name).value);
          }
          final definition = name == '__typename'
              ? _typeNameField
              : schema.fields[parent]?[name];
          if (definition == null) {
            fail('Unknown field "$parent.$name".', at: node.name);
          }
          _definitions[node] = definition;
          if (definition.args.isNotEmpty || node.arguments.isNotEmpty) {
            values.arguments(
              schema.argumentsOf(definition),
              node.arguments.map((a) => (name: a.name, value: a.value)),
              node.name,
            );
          }
          final child = baseType(definition.type);
          final composite =
              schema.fields.containsKey(child) || _abstract(child);
          if (node.selectionSet case final nested?) {
            if (!composite) {
              fail(
                'Leaf field "$parent.$name" cannot have a selection set.',
                at: node.name,
              );
            }
            if (_abstract(child)) wire.selectType(nested);
            _validate(child, nested, depth + 1, guarded: conditional);
          } else if (composite) {
            fail(
              'Field "$parent.$name" requires a selection set.',
              at: node.name,
            );
          }
          reachable.add(definition.type);
        case InlineFragmentNode():
          final owner = _scope(parent, node.typeCondition);
          _validate(
            owner,
            node.selectionSet,
            depth + 1,
            subscriptionRoot: subscriptionRoot,
            guarded: conditional,
          );
        case FragmentSpreadNode():
          final name = node.name.value;
          final fragment = allFragments[name];
          if (fragment == null) {
            fail('Unknown fragment "$name".', at: node.name);
          }
          final owner = _scope(
            parent,
            fragment.typeCondition,
            spread: node.name,
          );
          if (_visiting.contains(name)) {
            fail(
              'Fragment cycle: ${_visiting.join(' -> ')} -> $name.',
              at: node.name,
            );
          }
          if (!_validatedFragments.add((name, subscriptionRoot, conditional))) {
            continue;
          }
          fragments[name] = fragment;
          values.directives(
            fragment.directives,
            DirectiveLocation.fragmentDefinition,
          );
          _visiting.add(name);
          _validate(
            owner,
            fragment.selectionSet,
            depth + 1,
            subscriptionRoot: subscriptionRoot,
            guarded: conditional,
          );
          _visiting.remove(name);
      }
    }
  }

  String _scope(
    String parent,
    TypeConditionNode? condition, {
    NameNode? spread,
  }) {
    if (condition == null) return parent;
    final type = condition.on.name;
    final target = type.value;
    if (!schema.fields.containsKey(target) && !_abstract(target)) {
      fail('Expected a composite fragment type, got "$target".', at: type);
    }
    if (target != parent &&
        !schema
            .possibleTypes(parent)
            .any(schema.possibleTypes(target).contains)) {
      fail(
        'Cannot spread fragment on "$target" in "$parent".',
        at: spread ?? type,
      );
    }
    return target;
  }

  void _charge(int count, {int limit = 100000}) {
    _selectionCount += count;
    if (_selectionCount > limit) {
      fail('Operation exceeds $limit expanded selections.');
    }
  }

  _Group _collect(String parent, List<_Source> sources) {
    final grouped = <String, List<_Occurrence>>{};
    final spreads = <_Spread>[];
    final expanded = <(String, bool, String)>{};
    void visit(_Source source, int depth, Set<String>? applies) {
      if (depth > 128) fail('Fragment nesting exceeds 128.');
      for (final node in source.set.selections) {
        _charge(1);
        final conditional = source.conditional || _conditional.contains(node);
        if (node is FieldNode) {
          final key = (node.alias ?? node.name).value;
          (grouped[key] ??= []).add((
            node: node,
            owner: source.owner,
            conditional: conditional,
            applies: applies,
          ));
          continue;
        }
        final spread = node is FragmentSpreadNode
            ? fragments[node.name.value]!
            : null;
        final inline = node is InlineFragmentNode ? node : null;
        final owner =
            (spread?.typeCondition ?? inline?.typeCondition)?.on.name.value ??
            source.owner;
        var narrowed = applies;
        if (owner != parent && owner != source.owner) {
          narrowed = (applies ?? schema.possibleTypes(parent)).intersection(
            schema.possibleTypes(owner),
          );
          if (narrowed.isEmpty) continue;
        }
        if (spread != null &&
            !expanded.add((
              spread.name.value,
              conditional,
              narrowed?.join(',') ?? '*',
            ))) {
          continue;
        }
        if (spread != null && !conditional) {
          spreads.add((name: spread.name.value, applies: narrowed));
        }
        visit(
          (
            set: spread?.selectionSet ?? inline!.selectionSet,
            owner: owner,
            conditional: conditional,
            at: source.at,
          ),
          depth + 1,
          narrowed,
        );
      }
    }

    for (final source in sources) {
      visit(source, 0, null);
    }
    return (fields: grouped, spreads: spreads);
  }

  final _fieldIds = Map<FieldNode, int>.identity();
  final _merged = <(bool, String)>{};

  // GraphQL checks every branch, even one that can never match. Projection
  // skips those, so it cannot enforce this rule. Fields with one response key
  // need the same shape in all branches. Those that one object can have must
  // also be the same field with the same arguments.
  void _checkMerges(
    Iterable<(SelectionSetNode, String)> sets, {
    required bool shapeOnly,
    int depth = 0,
  }) {
    // A cached fragment may have been validated on a shorter path. Bound
    // these two walks independently, as in _project and _collect.
    if (depth > 128) fail('Selection nesting exceeds 128.');
    final keys = <String, List<_Field>>{};
    final visited = <String>{};
    void visit(SelectionSetNode set, String owner, int fragmentDepth) {
      if (fragmentDepth > 128) fail('Fragment nesting exceeds 128.');
      for (final node in wire.selections(set)) {
        // This also walks branches that never match. It builds no models, so
        // it can afford a higher limit.
        _charge(1, limit: 1000000);
        switch (node) {
          case FieldNode():
            final key = (node.alias ?? node.name).value;
            (keys[key] ??= []).add((node: node, owner: owner));
          case InlineFragmentNode():
            final type = node.typeCondition?.on.name.value;
            visit(node.selectionSet, type ?? owner, fragmentDepth + 1);
          case FragmentSpreadNode():
            if (!visited.add(node.name.value)) continue;
            final fragment = fragments[node.name.value]!;
            visit(
              fragment.selectionSet,
              fragment.typeCondition.on.name.value,
              fragmentDepth + 1,
            );
        }
      }
    }

    for (final (set, owner) in sets) {
      visit(set, owner, 0);
    }
    for (final MapEntry(key: key, value: fields) in keys.entries) {
      for (final group in shapeOnly ? [fields] : _sharedParents(fields)) {
        // Shared fragments repeat the same groups. Checking each one once keeps
        // nested fragments from multiplying the work.
        final ids = [
          for (final (:node, owner: _) in group)
            _fieldIds[node] ??= _fieldIds.length,
        ]..sort();
        if (!_merged.add((shapeOnly, ids.join(',')))) continue;
        final first = group.first.node;
        for (final (:node, owner: _) in group.skip(1)) {
          final same =
              _sameShape(_definitions[first]!.type, _definitions[node]!.type) &&
              (shapeOnly ||
                  first.name.value == node.name.value &&
                      _sameArguments(first, node));
          if (!same) {
            fail(
              'Conflicting fields for response key "$key". '
              'Use distinct aliases.',
              at: node.name,
            );
          }
        }
        if (first.selectionSet == null) continue;
        _checkMerges(
          [
            for (final (:node, owner: _) in group)
              (node.selectionSet!, baseType(_definitions[node]!.type)),
          ],
          shapeOnly: shapeOnly,
          depth: depth + 1,
        );
      }
    }
  }

  // An object can only be one concrete type, but any object might match an
  // interface or union.
  Iterable<List<_Field>> _sharedParents(List<_Field> fields) {
    if (fields.length == 1) return [fields];
    final shared = <_Field>[];
    final concrete = <String, List<_Field>>{};
    for (final field in fields) {
      final group = _abstract(field.owner)
          ? shared
          : concrete[field.owner] ??= [];
      group.add(field);
    }
    if (concrete.isEmpty) return [shared];
    if (shared.isEmpty) return concrete.values;
    // The initial walk charged each field once. Account for extra copies
    // before distributing interface selections across concrete branches.
    _charge(shared.length * (concrete.length - 1), limit: 1000000);
    return concrete.values.map((group) => [...shared, ...group]);
  }

  bool _sameShape(TypeNode a, TypeNode b) {
    if (a.isNonNull != b.isNonNull) return false;
    if (a is ListTypeNode && b is ListTypeNode) {
      return _sameShape(a.type, b.type);
    }
    if (a is! NamedTypeNode || b is! NamedTypeNode) return false;
    bool composite(String type) =>
        schema.fields.containsKey(type) || _abstract(type);
    return a.name.value == b.name.value ||
        composite(a.name.value) && composite(b.name.value);
  }

  List<FieldModel> _project(
    _Group groups,
    String concrete,
    int depth, {
    bool contract = false,
    String? path,
  }) {
    if (depth > 128) fail('Selection nesting exceeds 128.');
    final fields = <FieldModel>[];
    for (final spread in groups.spreads) {
      if (spread.applies?.contains(concrete) ?? true) {
        (_implementations[fields] ??= {}).add(spread.name);
      }
    }
    for (final entry in groups.fields.entries) {
      final initial = entry.value.first;
      // Only common leaves survive on future, unrecognized implementations.
      final leaf = initial.node.selectionSet == null;
      if (concrete.isEmpty && !leaf) continue;
      // Resolve the concrete declaration and guards while filtering the
      // group. Any unconditional occurrence preserves declared nullability.
      final occurrences = leaf ? null : <_Occurrence>[];
      _Occurrence? selected;
      var conditional = true;
      for (final field in entry.value) {
        if (field.applies?.contains(concrete) == false) continue;
        if (selected == null ||
            (field.owner == concrete && selected.owner != concrete)) {
          selected = field;
        }
        occurrences?.add(field);
        if (!field.conditional) conditional = false;
      }
      if (selected == null) continue;
      final first = selected.node;
      final declared = _definitions[first]!.type;
      final type = conditional ? _nullable(declared) : declared;
      if (occurrences == null) {
        fields.add(
          FieldModel(entry.key, type, const [], conditional: conditional),
        );
        if (selections != null && !contract && concrete.isNotEmpty) {
          _record(fields.last, selected, concrete);
        }
        continue;
      }
      final name = baseType(type);
      final sources = [
        for (final f in occurrences)
          (
            set: f.node.selectionSet!,
            owner: baseType(_definitions[f.node]!.type),
            conditional: occurrences.length > 1 && f.conditional,
            at: f.node.alias ?? f.node.name,
          ),
      ];
      final grouped = _collect(name, sources);
      final childPath = path == null ? null : _cachePath(path, entry.key);
      Set<String>? possibleResults;
      if (!contract && _abstract(name)) {
        for (final source in sources) {
          wire.selectType(source.set);
        }
      }
      if (childPath != null) {
        // A concrete implementation may narrow several interface return
        // types. Only its actual return types can appear in every source.
        final returned = schema.fields[concrete]![first.name.value]!.type;
        possibleResults = schema.possibleTypes(baseType(returned));
        _checkCache(baseType(returned), childPath, grouped, sources);
      }
      if (contract) {
        final nested = _project(
          grouped,
          _abstract(name) ? '' : name,
          depth + 1,
          contract: true,
        );
        if (nested.isNotEmpty) {
          fields.add(
            FieldModel(entry.key, type, nested, conditional: conditional),
          );
        }
      } else if (_abstract(name)) {
        final possible = schema.sortedPossibleTypes(name);
        // Every variant walks the group, including fields that only apply to
        // other variants. Bound that product before allocating the models.
        final width = grouped.fields.values.fold(
          1 + grouped.spreads.length,
          (size, group) => size + group.length,
        );
        _charge(possible.length * width);
        final cases = possible.associateWith(
          (member) => _project(
            grouped,
            member,
            depth + 1,
            path: possibleResults?.contains(member) == true ? childPath : null,
          ),
        );
        final common = _project(grouped, '', depth + 1);
        fields.add(
          FieldModel(
            entry.key,
            type,
            common,
            variants: Variants(wire.discriminator, cases),
            conditional: conditional,
          ),
        );
      } else {
        fields.add(
          FieldModel(
            entry.key,
            type,
            _project(grouped, name, depth + 1, path: childPath),
            conditional: conditional,
            composite: true,
          ),
        );
      }
      if (selections != null && !contract) {
        _record(fields.last, selected, concrete);
      }
    }
    return fields;
  }

  void _record(FieldModel model, _Occurrence selected, String concrete) {
    final declaration = _definitions[selected.node]!;
    // An interface and its implementing fields can have distinct defaults.
    // The response uses the declared type, but argument coercion runs on
    // the field of the concrete object resolving this branch.
    final actual = schema.fields[concrete]?[selected.node.name.value];
    selections![model] = (
      owner: selected.owner,
      declaration: declaration,
      arguments: (actual ?? declaration).args,
      bindings: selected.node.arguments,
    );
  }

  void _linkFragments(FragmentContracts contracts) {
    // Use the fragment's declared scope and its own selections. Extra fields
    // and stronger nullability at one use site must not leak into other uses.
    // Each operation has a separate budget for projecting its contracts.
    // Charge cached projections too, so ordering cannot affect acceptance.
    _selectionCount = 0;
    for (final entry in fragments.entries) {
      if (reachable.contractCosts[entry.key] case final cost?) {
        _charge(cost);
        continue;
      }
      final before = _selectionCount;
      final fragment = entry.value;
      final owner = fragment.typeCondition.on.name.value;
      final group = _collect(owner, [
        (
          set: fragment.selectionSet,
          owner: owner,
          conditional: false,
          at: fragment.name,
        ),
      ]);
      contracts.definitions[entry.key] = _project(
        group,
        _abstract(owner) ? '' : owner,
        0,
        contract: true,
      );
      reachable.contractCosts[entry.key] = _selectionCount - before;
    }
    for (final entry in _implementations.entries) {
      for (final name in entry.value) {
        final contract = contracts.definitions[name]!;
        if (contract.isNotEmpty) _implement(entry.key, contract, contracts);
      }
    }
  }

  // A guarded object may be selected again by the operation without the
  // fragment's children. Only promise a contract if all its getters survive
  // merging, including non-null getters inside nested objects and lists.
  final _byKey = Map<List<FieldModel>, Map<String, FieldModel>>.identity();
  bool _implement(
    List<FieldModel> selection,
    List<FieldModel> contract,
    FragmentContracts contracts,
  ) {
    if (contracts.interfaces[selection]?.contains(contract) ?? false) {
      return true;
    }
    final fields = _byKey.putIfAbsent(
      selection,
      () => selection.associateBy((field) => field.key),
    );
    for (final expected in contract) {
      final actual = fields[expected.key];
      if (actual == null ||
          expected.type.isNonNull && !actual.type.isNonNull ||
          expected.composite &&
              !_implement(actual.children, expected.children, contracts)) {
        return false;
      }
    }
    (contracts.interfaces[selection] ??= {}).add(contract);
    return true;
  }

  TypeNode _nullable(TypeNode type) => switch (type) {
    NamedTypeNode(:final name) => NamedTypeNode(name: name),
    ListTypeNode(:final type) => ListTypeNode(type: type, isNonNull: false),
    _ => throw StateError('Unknown type'),
  };

  bool _sameArguments(FieldNode a, FieldNode b) {
    if (a.arguments.length != b.arguments.length) return false;
    if (a.arguments.isEmpty) return true;
    // Validation has already rejected duplicate arguments and input fields.
    final arguments = a.arguments.associateBy((arg) => arg.name.value);
    return b.arguments.every(
      (arg) => sameInputValue(arguments[arg.name.value]?.value, arg.value),
    );
  }
}

// GraphQL input objects are unordered, including objects inside lists.
// List element order and variable identity still affect field merging.
bool sameInputValue(ValueNode? left, ValueNode right) {
  if (left is ObjectValueNode && right is ObjectValueNode) {
    if (left.fields.length != right.fields.length) return false;
    final fields = left.fields.associateBy((field) => field.name.value);
    return right.fields.every(
      (field) => sameInputValue(fields[field.name.value]?.value, field.value),
    );
  }
  if (left is ListValueNode && right is ListValueNode) {
    if (left.values.length != right.values.length) return false;
    for (final (index, item) in left.values.indexed) {
      if (!sameInputValue(item, right.values[index])) return false;
    }
    return true;
  }
  if (left is StringValueNode && right is StringValueNode) {
    return left.value == right.value;
  }
  return left == right;
}

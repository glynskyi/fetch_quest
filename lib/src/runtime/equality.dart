/// Whether [a] and [b] have the same contents.
///
/// Lists compare in order. Maps compare by their actual keys using Dart key
/// equality, independent of custom lookup rules. Use acyclic data with unique
/// keys, as in decoded JSON. Everything else uses `==`. Generated models,
/// `Optional` and `GraphQLResult` compare this way.
///
/// A scalar codec can use this and [deepHash] to compare a class that wraps
/// decoded JSON.
bool deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List<Object?>) {
    if (b is! List<Object?> || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map<Object?, Object?>) {
    if (b is! Map<Object?, Object?> || a.length != b.length) return false;
    // A custom map may ignore case or use identity. Its lookup rules could
    // make equality asymmetric or disagree with the keys used by deepHash.
    // Match each actual key at most once using ordinary Dart equality.
    final remaining = Map<Object?, Object?>.of(b);
    if (remaining.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      // A missing key differs from a null value.
      if (!remaining.containsKey(key) ||
          !deepEquals(value, remaining.remove(key))) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

/// A hash code for the contents of [value], consistent with [deepEquals].
int deepHash(Object? value) => switch (value) {
  final List<Object?> list => Object.hashAll(list.map(deepHash)),
  final Map<Object?, Object?> map => Object.hashAllUnordered(
    map.entries.map((entry) => Object.hash(entry.key, deepHash(entry.value))),
  ),
  _ => value.hashCode,
};

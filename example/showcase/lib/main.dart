import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vicodin/vicodin.dart';

import 'catalog_view.dart';
import 'data/catalog.dart';
import 'inspector.dart';
import 'theme.dart';

void main() => runApp(Framecast(services: services()));

final _catalogModule = Module((r) {
  r.singleton<GraphQLClient>(
    (_) => createAniListClient(),
    dispose: (client) => client.close(),
  );
  r.singleton<Catalog>((c) => Catalog(c()));
});

/// Framecast owns this component. An injected [client] stays caller-owned.
Component services({GraphQLClient? client}) => Component(
  [_catalogModule],
  overrides: [
    if (client != null) Module((r) => r.value<GraphQLClient>(client)),
  ],
);

class Framecast extends StatelessWidget {
  const Framecast({super.key, required this.services});
  final Component services;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Framecast',
    debugShowCheckedModeBanner: false,
    theme: frameTheme(),
    home: _Home(services, key: ObjectKey(services)),
  );
}

class _Home extends StatefulWidget {
  const _Home(this.services, {super.key});
  final Component services;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _scaffold = GlobalKey<ScaffoldState>();
  Medium _medium = Medium.anime;
  Ranking _ranking = Ranking.trending;
  String? _term;
  int _page = 1;
  int _serial = 0;
  bool _loading = true;
  GraphQLResult<Snapshot>? _response;
  String? _fault;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    unawaited(widget.services.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    final ticket = ++_serial;
    setState(() {
      _loading = true;
      _fault = null;
    });
    try {
      final result = await widget.services<Catalog>().load(
        medium: _medium,
        ranking: _ranking,
        search: _term,
        page: _page,
      );
      // A slow response must not replace a more recent search.
      if (!mounted || ticket != _serial) return;
      setState(() {
        final page = result.data;
        if (page == null || (page.titles.isEmpty && result.isPartial)) {
          _fault = result.errors.isEmpty
              ? 'AniList returned no catalog. Try again.'
              : result.errors.map((error) => error.message).join('\n');
        } else {
          _response = result;
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted || ticket != _serial) return;
      setState(() {
        _loading = false;
        _fault = switch (error) {
          GraphQLTransportException(statusCode: 429) =>
            'AniList is rate limiting requests. Wait a minute and try again.',
          GraphQLTransportException(timeoutPhase: != null) =>
            'AniList took too long to respond. Try again.',
          GraphQLProtocolException() =>
            'The response did not match the GraphQL schema.',
          _ => 'Could not load data from AniList. Check your connection and retry.',
        };
      });
    }
  }

  void _browse({Medium? medium, Ranking? ranking, int page = 1}) {
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (medium != null) {
      _medium = medium;
      _search.clear();
      _term = null;
    }
    _ranking = ranking ?? _ranking;
    _page = page;
    _response = null;
    unawaited(_load());
  }

  void _submit(String text) {
    final term = text.trim();
    _term = term.isEmpty ? null : term;
    _browse();
  }

  @override
  Widget build(BuildContext context) {
    final result = _response?.data;
    final warnings = [
      ?_fault,
      ...?_response?.errors.map((error) => error.message),
    ];
    return Scaffold(
      key: _scaffold,
      endDrawer: result == null
          ? null
          : QueryInspector(
              document: result.document,
              variables: result.variables,
              types: result.activityCounts,
            ),
      body: SafeArea(
        child: Column(
          children: [
            _Header(
              medium: _medium,
              change: (medium) {
                if (medium != _medium) _browse(medium: medium);
              },
              search: _search,
              submit: _submit,
              inspect: result == null
                  ? null
                  : () => _scaffold.currentState!.openEndDrawer(),
            ),
            SizedBox(
              height: 2,
              child: _loading
                  ? const LinearProgressIndicator(minHeight: 2)
                  : null,
            ),
            Expanded(
              child: switch (result) {
                null when _loading => const Center(
                  child: Text(
                    'Loading from AniList…',
                    style: TextStyle(color: muted),
                  ),
                ),
                null => _Message(
                  message: _fault!,
                  button: 'Retry',
                  action: _load,
                ),
                _ when result.titles.isEmpty => _Message(
                  message: _term == null
                      ? 'No titles found.'
                      : 'No results for “$_term”.',
                  button: 'Back to browse',
                  action: () => _browse(medium: _medium),
                ),
                _ => RefreshIndicator(
                  onRefresh: _load,
                  child: CatalogView(
                    key: ObjectKey(result),
                    controller: _scroll,
                    snapshot: result,
                    ranking: _ranking,
                    medium: _medium,
                    search: _term,
                    page: _page,
                    onPage: (page) => _browse(page: page),
                    onRanking: (ranking) => _browse(ranking: ranking),
                    warning: warnings.isEmpty ? null : warnings.join('\n'),
                    refresh: _loading ? null : _load,
                  ),
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.medium,
    required this.change,
    required this.search,
    required this.submit,
    required this.inspect,
  });
  final Medium medium;
  final ValueChanged<Medium> change;
  final TextEditingController search;
  final ValueChanged<String> submit;
  final VoidCallback? inspect;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 800;
    final field = SizedBox(
      height: 42,
      child: TextField(
        controller: search,
        textInputAction: TextInputAction.search,
        onSubmitted: submit,
        style: const TextStyle(fontSize: 14, color: ink),
        decoration: InputDecoration(
          hintText: width < 360 ? 'Search' : 'Search ${medium.name}',
          hintStyle: const TextStyle(color: muted),
          prefixIcon: IconButton(
            tooltip: 'Run search',
            color: muted,
            onPressed: () => submit(search.text),
            icon: const Icon(Icons.search_rounded, size: 22),
          ),
          suffixIcon: ValueListenableBuilder(
            valueListenable: search,
            builder: (_, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      search.clear();
                      submit('');
                    },
                    icon: const Icon(Icons.close, size: 18),
                  ),
          ),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 12,
          ),
          fillColor: surface,
          filled: true,
          enabledBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: edge),
            borderRadius: BorderRadius.circular(12),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: primary),
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
    final tabs = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in Medium.values)
          Semantics(
            selected: medium == item,
            child: TextButton(
              onPressed: () => change(item),
              style: TextButton.styleFrom(
                foregroundColor: item == medium ? primary : muted,
                padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 14),
                minimumSize: const Size(44, 44),
              ),
              child: Text(
                item == Medium.anime ? 'Anime' : 'Manga',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
      ],
    );
    final inspectButton = OutlinedButton.icon(
      onPressed: inspect,
      icon: const Icon(Icons.code_rounded, size: 20),
      label: const Text('Query', style: TextStyle(fontWeight: FontWeight.w700)),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        side: const BorderSide(color: edge),
        foregroundColor: ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    return Container(
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: edge)),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 36,
        vertical: compact ? 12 : 18,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1240),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const FrameLogo(),
                if (!compact) ...[
                  const SizedBox(width: 36),
                  tabs,
                  const Spacer(),
                  SizedBox(width: width < 960 ? 205 : 285, child: field),
                  const SizedBox(width: 12),
                ] else
                  const Spacer(),
                inspectButton,
              ],
            ),
            if (compact) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  tabs,
                  const SizedBox(width: 8),
                  Expanded(child: field),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.message,
    required this.button,
    required this.action,
  });
  final String message;
  final String button;
  final VoidCallback action;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.travel_explore_outlined, size: 46, color: violet),
          const SizedBox(height: 18),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: action, child: Text(button)),
        ],
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/books_provider.dart';
import '../services/archive_search.dart';
import '../services/discovery_service.dart';
import 'catalog_browser.dart';

class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  static const _preference = 'discover.archiveHost';
  static const _zPreference = 'discover.zLibraryHost';
  final _form = GlobalKey<FormState>();
  String _host = ArchiveSearch.hosts.first;
  String _zHost = ArchiveSearch.zLibraryHost;
  final _query = TextEditingController();
  bool _spanish = false;
  bool _opening = false;
  bool _uploading = false;
  Catalog _source = Catalog.zLibrary;
  List<DiscoveryHit>? _hits;
  bool _searching = false;
  String? _error;
  String? _adding;
  final _added = <String, String>{};
  int _revision = 0;

  void _reset() {
    _revision++;
    _hits = null;
    _error = null;
    _searching = false;
  }

  Future<void> _lookup() async {
    final query = _query.text.trim();
    if (query.isEmpty) {
      _message('Escribe qué quieres buscar.');
      return;
    }
    final revision = ++_revision;
    setState(() {
      _searching = true;
      _hits = null;
      _error = null;
    });
    try {
      final hits = await ref
          .read(discoveryProvider)
          .search(_source, query, _spanish);
      if (mounted && revision == _revision) setState(() => _hits = hits);
    } on ArchiveAccessDenied {
      if (mounted && revision == _revision) {
        setState(
          () => _error =
              'Anna’s Archive ha rechazado el acceso del servidor. Prueba la vista integrada.',
        );
      }
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(
          () => _error = _source == Catalog.anna
              ? 'Anna’s Archive no ha devuelto resultados verificables. Prueba en el navegador o consulta Gutenberg.'
              : 'No se pudo consultar Gutenberg. Vuelve a intentarlo.',
        );
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _searching = false);
    }
  }

  Future<void> _add(String id) async {
    if (_adding != null) return;
    setState(() => _adding = id);
    try {
      final books = ref.read(booksProvider.notifier);
      final result = await ref.read(discoveryProvider).importGutenberg(id);
      if (books.mounted) await books.fetchBooks();
      if (!mounted) return;
      setState(() => _added[id] = result.id);
      _message(
        result.duplicate
            ? 'Ya estaba en tu biblioteca.'
            : 'Libro añadido a tu biblioteca.',
      );
    } catch (_) {
      _message(
        'No se pudo confirmar la importación. Revisa tu biblioteca antes de reintentar.',
      );
    } finally {
      if (mounted) setState(() => _adding = null);
    }
  }

  Future<void> _details(String id) async {
    try {
      final site = ArchiveSearch.origin(_host);
      if (site == null || !RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
        _message('No se pudo abrir la ficha.');
        return;
      }
      await _browse(site.replace(path: '/md5/$id'));
    } catch (_) {
      _message('No se pudo abrir la ficha.');
    }
  }

  Widget _result(DiscoveryHit hit) {
    final bookId = _added[hit.id];
    return Card(
      child: ListTile(
        leading: _source == Catalog.gutenberg
            ? SizedBox(
                width: 38,
                height: 54,
                child: Image.network(
                  'https://www.gutenberg.org/cache/epub/${hit.id}/pg${hit.id}.cover.small.jpg',
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.menu_book_outlined),
                ),
              )
            : null,
        title: Text(hit.title, maxLines: 3, overflow: TextOverflow.ellipsis),
        subtitle: hit.author.isEmpty
            ? null
            : Text(hit.author, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: _source == Catalog.anna
            ? IconButton(
                tooltip: 'Abrir ficha',
                icon: const Icon(Icons.open_in_new),
                onPressed: () => _details(hit.id),
              )
            : _adding == hit.id
            ? const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : bookId != null
            ? TextButton(
                onPressed: () => context.push('/reader/$bookId'),
                child: const Text('Leer'),
              )
            : IconButton.filled(
                tooltip: 'Añadir a mi biblioteca',
                onPressed: _adding == null ? () => _add(hit.id) : null,
                icon: const Icon(Icons.add),
              ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final saved = ArchiveSearch.origin(prefs.getString(_preference) ?? '');
      final zHost = prefs.getString(_zPreference);
      if (!mounted) return;
      setState(() {
        if (saved != null) _host = saved.host;
        if (zHost != null && ArchiveSearch.zLibraryHosts.contains(zHost)) {
          _zHost = zHost;
        }
      });
    });
  }

  Future<void> _selectHost(String? value) async {
    if (value == null) return;
    final zLibrary = _source == Catalog.zLibrary;
    setState(() {
      if (zLibrary) {
        _zHost = value;
      } else {
        _host = value;
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(zLibrary ? _zPreference : _preference, value);
    } catch (_) {
      _message('No se pudo guardar el dominio para la próxima vez.');
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _browse(Uri url) => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => CatalogBrowser(search: url)));

  Future<void> _search({bool external = false}) async {
    final zLibrary = _source == Catalog.zLibrary;
    if (_opening || (!zLibrary && !_form.currentState!.validate())) return;
    final url = zLibrary
        ? ArchiveSearch.zLibrary(_query.text, spanish: _spanish, host: _zHost)
        : ArchiveSearch.search(
            ArchiveSearch.origin(_host)!,
            _query.text,
            spanish: _spanish,
          );
    setState(() => _opening = true);
    try {
      if (!external) {
        await _browse(url);
      } else if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        _message('No se pudo abrir el navegador.');
        return;
      }
    } catch (_) {
      _message('No se pudo abrir la búsqueda.');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _import() async {
    setState(() => _uploading = true);
    try {
      final added = await ref.read(booksProvider.notifier).uploadEpub();
      if (added) _message('Libro añadido a tu biblioteca.');
    } catch (_) {
      _message(
        'No se pudo importar el EPUB. Comprueba el archivo y la conexión.',
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final zLibrary = _source == Catalog.zLibrary;
    final selectedHost = zLibrary ? _zHost : _host;
    final hosts = zLibrary ? ArchiveSearch.zLibraryHosts : ArchiveSearch.hosts;
    return Scaffold(
      appBar: AppBar(title: const Text('Descubrir')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  SegmentedButton<Catalog>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: Catalog.zLibrary,
                        label: Text('Z-Library'),
                      ),
                      ButtonSegment(
                        value: Catalog.anna,
                        label: Text('Anna’s Archive'),
                      ),
                      ButtonSegment(
                        value: Catalog.gutenberg,
                        label: Text('Gutenberg'),
                      ),
                    ],
                    selected: {_source},
                    onSelectionChanged: (value) => setState(() {
                      _source = value.single;
                      _reset();
                    }),
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _query,
                    maxLength: 200,
                    onChanged: (_) => setState(_reset),
                    textInputAction: TextInputAction.search,
                    onFieldSubmitted: (_) =>
                        _source == Catalog.gutenberg ? _lookup() : _search(),
                    decoration: InputDecoration(
                      counterText: '',
                      labelText: _source != Catalog.gutenberg
                          ? 'Título, autor o ISBN'
                          : 'Título o autor',
                      prefixIcon: const Icon(Icons.search),
                    ),
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Escribe qué quieres buscar.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      const Chip(label: Text('EPUB')),
                      FilterChip(
                        label: const Text('Solo español'),
                        selected: _spanish,
                        onSelected: (value) => setState(() {
                          _spanish = value;
                          _reset();
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_source != Catalog.gutenberg) ...[
                    DropdownButtonFormField<String>(
                      key: ValueKey(selectedHost),
                      initialValue: selectedHost,
                      isExpanded: true,
                      menuMaxHeight: 320,
                      decoration: const InputDecoration(
                        labelText: 'Dominio del catálogo',
                        prefixIcon: Icon(Icons.language),
                      ),
                      items: [
                        for (final host in hosts)
                          DropdownMenuItem(value: host, child: Text(host)),
                      ],
                      onChanged: _selectHost,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _opening ? null : () => _search(),
                      icon: const Icon(Icons.search),
                      label: Text(
                        _source == Catalog.zLibrary &&
                                _query.text.trim().isEmpty
                            ? 'Abrir Z-Library'
                            : 'Buscar en Rucio',
                      ),
                    ),
                    if (_source == Catalog.zLibrary)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'Si el sitio no carga, elige otro dominio y vuelve a intentarlo. Se conservarán la búsqueda y los filtros.',
                        ),
                      )
                    else
                      TextButton(
                        onPressed: _searching ? null : _lookup,
                        child: const Text('Consultar servidor'),
                      ),
                  ] else
                    FilledButton.icon(
                      onPressed: _searching ? null : _lookup,
                      icon: const Icon(Icons.search),
                      label: const Text('Buscar'),
                    ),
                  if (_searching) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!),
                    if (_source == Catalog.anna)
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _source = Catalog.gutenberg;
                            _reset();
                          });
                          _lookup();
                        },
                        icon: const Icon(Icons.search),
                        label: const Text('Buscar en Gutenberg'),
                      ),
                  ],
                  if (_hits?.isEmpty == true)
                    const Text('Sin coincidencias en esta página.'),
                  if (_source == Catalog.gutenberg)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Pulsa + para guardar el EPUB directamente en tu biblioteca.',
                      ),
                    ),
                  ...?_hits?.map(_result),
                  if (_source != Catalog.gutenberg) ...[
                    OutlinedButton.icon(
                      onPressed: _opening
                          ? null
                          : () => _search(external: true),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Buscar en el navegador'),
                    ),
                  ],
                  const Divider(height: 52),
                  Text('Añadir a mi biblioteca', style: theme.titleLarge),
                  const SizedBox(height: 8),
                  const Text(
                    'Si ya has descargado el EPUB, selecciónalo para subirlo a tu biblioteca de Rucio.',
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _uploading ? null : _import,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Importar EPUB'),
                  ),
                  if (_uploading) const LinearProgressIndicator(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/books_provider.dart';
import '../services/archive_search.dart';

class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  static const _preference = 'discover.archiveHost';
  final _form = GlobalKey<FormState>();
  final _host = TextEditingController();
  final _query = TextEditingController();
  bool _spanish = false;
  bool _opening = false;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted && _host.text.isEmpty) {
        _host.text = prefs.getString(_preference) ?? '';
      }
    });
  }

  @override
  void dispose() {
    _host.dispose();
    _query.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _search() async {
    if (_opening || !_form.currentState!.validate()) return;
    final site = ArchiveSearch.origin(_host.text)!;
    final url = ArchiveSearch.search(site, _query.text, spanish: _spanish);
    setState(() => _opening = true);
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_preference, site.host);
      } else {
        _message('No se pudo abrir el navegador.');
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
                  Text('Anna’s Archive', style: theme.headlineSmall),
                  const SizedBox(height: 8),
                  const Text(
                    'La búsqueda se abrirá en tu navegador. Rucio solo recuerda el dominio en este dispositivo.',
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _host,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Dominio de confianza',
                      prefixIcon: Icon(Icons.language),
                    ),
                    validator: (value) =>
                        ArchiveSearch.origin(value ?? '') == null
                        ? 'Introduce solo el dominio, sin rutas ni claves.'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _query,
                    textInputAction: TextInputAction.search,
                    onFieldSubmitted: (_) => _search(),
                    decoration: const InputDecoration(
                      labelText: 'Título, autor o ISBN',
                      prefixIcon: Icon(Icons.search),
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
                        onSelected: (value) => setState(() => _spanish = value),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _opening ? null : _search,
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Buscar en el navegador'),
                  ),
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

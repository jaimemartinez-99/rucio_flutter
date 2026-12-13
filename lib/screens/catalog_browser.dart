import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_windows/webview_windows.dart' as win;

import '../providers/books_provider.dart';
import '../services/catalog_download.dart';
import '../widgets/rucio_loading.dart';

class CatalogBrowser extends ConsumerStatefulWidget {
  const CatalogBrowser({super.key, required this.search});
  final Uri search;

  @override
  ConsumerState<CatalogBrowser> createState() => _CatalogBrowserState();
}

class _CatalogBrowserState extends ConsumerState<CatalogBrowser> {
  static const _downloads = MethodChannel('rucio/catalog_download');
  final _subscriptions = <StreamSubscription<dynamic>>[];
  win.WebviewController? _desktop;
  WebViewController? _mobile;
  late String _host = widget.search.host;
  bool _loading = true;
  bool _failed = false;
  bool _back = false;
  bool _busy = false;
  String? _lastBook;
  double? _progress;
  CatalogDownload? _transfer;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  void _update(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 35), _fail);
    _update(() {
      _loading = true;
      _failed = false;
    });
  }

  void _finish() {
    _timer?.cancel();
    _update(() => _loading = false);
  }

  void _fail() {
    _timer?.cancel();
    _update(() {
      _failed = true;
      _loading = false;
    });
  }

  void _location(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return;
    _update(() => _host = uri.host);
  }

  Future<void> _open() async {
    _start();
    try {
      if (Platform.isWindows) {
        final controller = win.WebviewController();
        await controller.initialize();
        if (!mounted) {
          await controller.dispose();
          return;
        }
        _desktop = controller;
        _subscriptions.addAll([
          controller.url.listen(_location),
          controller.historyChanged.listen(
            (event) => _update(() => _back = event.canGoBack),
          ),
          controller.loadingState.listen((state) {
            if (state == win.LoadingState.loading) _start();
            if (state == win.LoadingState.navigationCompleted) _finish();
          }),
          controller.onLoadError.listen((error) {
            if (error == win.WebErrorStatus.WebErrorStatusOperationCanceled) {
              _finish();
            } else {
              _fail();
            }
          }),
        ]);
        await controller.setPopupWindowPolicy(
          win.WebviewPopupWindowPolicy.sameWindow,
        );
        if (!mounted) return;
        unawaited(_listenForFiles());
      } else {
        final controller = WebViewController();
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        await controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) =>
                Uri.tryParse(request.url)?.scheme == 'https'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent,
            onPageStarted: (url) {
              _location(url);
              _start();
            },
            onPageFinished: (url) async {
              _location(url);
              _finish();
              final back = await controller.canGoBack();
              _update(() => _back = back);
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true) _fail();
            },
          ),
        );
        if (!mounted) return;
        _mobile = controller;
        if (controller.platform is AndroidWebViewController) {
          final id = (controller.platform as AndroidWebViewController)
              .webViewIdentifier;
          _downloads.setMethodCallHandler((call) async {
            if (!mounted ||
                call.method != 'download' ||
                call.arguments['id'] != id) {
              return;
            }
            _finish();
            final uri = Uri.tryParse(call.arguments['url'] as String);
            if (!CatalogDownload.supported(uri)) {
              _message('Este enlace no admite importación directa.');
              return;
            }
            await _offer(call.arguments['name'] as String, uri: uri);
          });
          await _downloads.invokeMethod<void>('listen', id);
        }
      }
      if (mounted) await _load();
    } catch (_) {
      _fail();
    }
  }

  Future<void> _listenForFiles() async {
    try {
      final directory = await getDownloadsDirectory();
      if (!mounted || directory == null) return;
      _subscriptions.add(
        CatalogDownload.arrivals(directory).listen(
          (file) {
            if (mounted &&
                !_busy &&
                ModalRoute.of(context)?.isCurrent == true) {
              unawaited(_offer(file.uri.pathSegments.last, file: file));
            }
          },
          onError: (Object _) =>
              _message('Usa Importar EPUB para seleccionar el archivo.'),
        ),
      );
    } catch (_) {
      _message('Usa Importar EPUB para seleccionar el archivo.');
    }
  }

  Future<void> _load() async {
    _start();
    try {
      if (_desktop == null && _mobile == null) {
        await _open();
        return;
      }
      await _desktop?.loadUrl(widget.search.toString());
      await _mobile?.loadRequest(widget.search);
    } catch (_) {
      _fail();
    }
  }

  Future<void> _previous() async {
    if (!_back) {
      Navigator.of(context).pop();
      return;
    }
    await _desktop?.goBack();
    await _mobile?.goBack();
  }

  Future<void> _offer(String name, {File? file, Uri? uri}) async {
    if (_busy || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Añadir a tu biblioteca?'),
        content: Text(
          '$name\n\n${file != null ? 'Archivo nuevo en Descargas' : 'Descarga desde ${uri!.host}'} · Se guardará en Supabase.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Añadir'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    await _save(() async {
      final books = ref.read(booksProvider.notifier);
      void progress(double? value) => _update(() => _progress = value);
      _transfer = CatalogDownload();
      final bytes = file == null
          ? await _transfer!.fetch(uri!, progress)
          : await CatalogDownload.collect(
              file.openRead(),
              await file.length(),
              progress,
            );
      if (!mounted) return false;
      progress(null);
      final id = await books.uploadBytes(bytes, name, fromCatalog: true);
      if (mounted && id != null) setState(() => _lastBook = id);
      return id != null;
    });
  }

  Future<void> _save(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (await action()) _message('Libro añadido a tu biblioteca.');
    } on FormatException catch (error) {
      _message(error.message);
    } on StateError catch (error) {
      _message(error.message);
    } catch (_) {
      _message('No se pudo importar. Puedes seleccionar el EPUB descargado.');
    } finally {
      _transfer?.close();
      _transfer = null;
      _update(() {
        _progress = null;
        _busy = false;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _transfer?.close();
    if (Platform.isAndroid) _downloads.setMethodCallHandler(null);
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    unawaited(_desktop?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_back,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _back) unawaited(_previous());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            onPressed: _previous,
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Atrás',
          ),
          title: Text(
            _host,
            style: Theme.of(context).textTheme.titleSmall,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              tooltip: 'Repetir búsqueda',
            ),
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
              tooltip: 'Cerrar catálogo',
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (_loading || _busy) LinearProgressIndicator(value: _progress),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_desktop != null)
                      win.Webview(
                        _desktop!,
                        permissionRequested: (_, _, _) =>
                            win.WebviewPermissionDecision.deny,
                      )
                    else if (_mobile != null)
                      WebViewWidget(controller: _mobile!)
                    else if (!_failed)
                      const RucioLoading(),
                    if (_failed)
                      ColoredBox(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        child: Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.cloud_off_outlined, size: 40),
                                const SizedBox(height: 12),
                                Text(
                                  'No se pudo conectar con $_host.',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: _load,
                                  child: const Text('Reintentar'),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    try {
                                      if (await launchUrl(
                                        widget.search,
                                        mode: LaunchMode.externalApplication,
                                      )) {
                                        return;
                                      }
                                    } catch (_) {}
                                    _message('No se pudo abrir el navegador.');
                                  },
                                  child: const Text('Abrir en el navegador'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  if (_lastBook != null && !_busy)
                    FilledButton.icon(
                      onPressed: () => context.go('/reader/$_lastBook'),
                      icon: const Icon(Icons.menu_book_outlined),
                      label: const Text('Leer ahora'),
                    ),
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _save(
                            ref.read(booksProvider.notifier).uploadEpub,
                          ),
                    icon: const Icon(Icons.library_add_outlined),
                    label: Text(_busy ? 'Importando…' : 'Importar EPUB'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

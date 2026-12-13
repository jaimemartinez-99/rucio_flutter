class ArchiveSearch {
  static const zLibraryHost = 'z-library.gy';

  static Uri zLibrary(String query, {required bool spanish}) {
    final text = query.trim();
    if (text.isEmpty) return Uri.https(zLibraryHost, '/');
    return Uri(
      scheme: 'https',
      host: zLibraryHost,
      pathSegments: ['s', text, ''],
      queryParameters: {
        'extensions[]': 'EPUB',
        if (spanish) 'languages[]': 'spanish',
      },
    );
  }

  static const hosts = [
    'annas-archive.gd',
    'annas-archive.gl',
    'annas-archive.pk',
  ];

  static Uri? origin(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !hosts.contains(uri.host)) {
      return null;
    }
    return Uri.https(uri.host, '/');
  }

  static Uri search(Uri site, String query, {required bool spanish}) {
    return site.replace(
      path: '/search',
      queryParameters: {
        'q': query.trim(),
        'ext': 'epub',
        if (spanish) 'lang': 'es',
      },
    );
  }
}

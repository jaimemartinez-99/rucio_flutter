class ArchiveSearch {
  static const zLibraryHost = 'z-lib.sk';
  static const zLibraryHosts = [
    zLibraryHost,
    'z-library.im',
    'z-library.sk',
    'z-lib.fm',
    '1lib.sk',
    'z-lib.gd',
    'z-lib.gl',
    'z-lib.by',
    'z-library.website',
    'zlib.bz',
    'z-library.qa',
    'z-library.ec',
  ];

  static Uri zLibrary(
    String query, {
    required bool spanish,
    String host = zLibraryHost,
  }) {
    if (!zLibraryHosts.contains(host)) throw ArgumentError.value(host, 'host');
    final text = query.trim();
    if (text.isEmpty) return Uri.https(host, '/');
    return Uri(
      scheme: 'https',
      host: host,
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

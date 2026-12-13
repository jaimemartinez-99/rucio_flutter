class ArchiveSearch {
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
        !RegExp(r'^(?:[a-z0-9-]+\.)+[a-z]{2,}$').hasMatch(uri.host)) {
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

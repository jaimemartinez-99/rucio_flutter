import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

class CatalogDownload {
  static const limit = 32 * 1024 * 1024;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  static bool supported(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      uri.host.contains('.') &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      InternetAddress.tryParse(uri.host) == null &&
      !uri.host.endsWith('.local') &&
      !uri.host.endsWith('.localhost');

  static Stream<File> arrivals(Directory directory) async* {
    await for (final event in directory.watch(
      events: FileSystemEvent.create | FileSystemEvent.move,
    )) {
      final path = event is FileSystemMoveEvent
          ? event.destination
          : event.path;
      if (path == null ||
          event.isDirectory ||
          !path.toLowerCase().endsWith('.epub')) {
        continue;
      }
      yield File(path);
    }
  }

  static Future<Uint8List> collect(
    Stream<List<int>> stream,
    int size,
    void Function(double?) progress,
  ) async {
    if (size > limit) throw const FormatException('El EPUB supera los 32 MB.');
    final buffer = BytesBuilder(copy: false);
    int last = -1;
    await for (final chunk in stream.timeout(const Duration(seconds: 30))) {
      if (buffer.length + chunk.length > limit) {
        throw const FormatException('El EPUB supera los 32 MB.');
      }
      buffer.add(chunk);
      if (size > 0) {
        final percent = (buffer.length * 100 ~/ size).clamp(0, 100);
        if (percent != last) progress(percent / 100);
        last = percent;
      }
    }
    final bytes = buffer.takeBytes();
    if (bytes.length < 4 ||
        bytes[0] != 80 ||
        bytes[1] != 75 ||
        (size > 0 && size != bytes.length)) {
      throw const FormatException(
        'El archivo está incompleto o no es un EPUB.',
      );
    }
    return bytes;
  }

  Future<Uint8List> fetch(Uri uri, void Function(double?) progress) async {
    if (!supported(uri)) {
      throw const FormatException('Enlace de descarga no admitido.');
    }
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok) {
      throw const FormatException(
        'El servidor no entregó el EPUB. Prueba a descargarlo desde el navegador.',
      );
    }
    return collect(response, response.contentLength, progress);
  }

  void close() => _client.close(force: true);
}

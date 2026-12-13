import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum Catalog { anna, zLibrary, gutenberg }

class ArchiveAccessDenied implements Exception {
  const ArchiveAccessDenied();
}

typedef DiscoveryHit = ({String id, String title, String author});
typedef ImportResult = ({String id, bool duplicate});

final discoveryProvider = Provider(
  (ref) => DiscoveryService(Supabase.instance.client),
);

class DiscoveryService {
  DiscoveryService(this.client);
  final SupabaseClient client;

  Future<List<DiscoveryHit>> search(
    Catalog source,
    String query,
    bool spanish,
  ) async {
    if (source == Catalog.zLibrary) {
      throw UnsupportedError('Z-Library se consulta en la vista integrada.');
    }
    late final FunctionResponse response;
    try {
      response = await client.functions
          .invoke(
            'rucio-discover',
            body: {
              'action': 'search',
              'source': source.name,
              'query': query.trim(),
              'spanish': spanish,
            },
          )
          .timeout(const Duration(seconds: 25));
    } on FunctionException catch (error) {
      final details = error.details;
      if (source == Catalog.anna &&
          details is Map &&
          const {'upstream_403', 'verification'}.contains(details['error'])) {
        throw const ArchiveAccessDenied();
      }
      rethrow;
    }
    return [
      for (final item in response.data['results'] as List)
        (
          id: item['id'] as String,
          title: item['title'] as String,
          author: item['author'] as String,
        ),
    ];
  }

  Future<ImportResult> importGutenberg(String id) async {
    final response = await client.functions
        .invoke(
          'rucio-discover',
          body: {'action': 'import', 'source': 'gutenberg', 'id': id},
        )
        .timeout(const Duration(seconds: 85));
    return (
      id: response.data['id'] as String,
      duplicate: response.data['duplicate'] as bool,
    );
  }
}

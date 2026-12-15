import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsstool/src/services/official_cloud_service.dart';

void main() {
  const identityCode = 'AbCd1234EfGh56';

  for (final asset in ['feeds', 'articles']) {
    Future<Map<String, dynamic>> download(HttpOfficialCloudService service) {
      return asset == 'feeds'
          ? service.downloadFeeds(identityCode)
          : service.downloadArticles(identityCode);
    }

    test('missing $asset snapshot is not an empty collection', () async {
      final client = MockClient((_) async => http.Response('', 404));
      addTearDown(client.close);
      final service = HttpOfficialCloudService(
        client: client,
        baseUrl: 'https://example.org',
      );
      await expectLater(
        download(service),
        throwsA(isA<CloudServiceException>().having(
          (error) => error.kind,
          'kind',
          CloudServiceErrorKind.notFound,
        )),
      );
    });

    test('explicit empty $asset snapshot is accepted', () async {
      final client = MockClient((_) async => http.Response('{"$asset":[]}', 200));
      addTearDown(client.close);
      final service = HttpOfficialCloudService(
        client: client,
        baseUrl: 'https://example.org',
      );
      expect((await download(service))[asset], isEmpty);
    });
  }
}

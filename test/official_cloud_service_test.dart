import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsstool/src/services/official_cloud_service.dart';

void main() {
  test('404 on a required collection does not produce an empty backup',
      () async {
    final HttpOfficialCloudService service = HttpOfficialCloudService(
      baseUrl: 'https://example.com',
      client:
          MockClient((http.Request request) async => http.Response('', 404)),
    );
    const String identityCode = 'AbCd1234EfGh56';
    final Matcher missing = throwsA(
      isA<CloudServiceException>().having(
        (CloudServiceException error) => error.kind,
        'kind',
        CloudServiceErrorKind.notFound,
      ),
    );
    await expectLater(service.downloadFeeds(identityCode), missing);
    await expectLater(service.downloadArticles(identityCode), missing);
    expect(await service.downloadAvatar(identityCode), isNull);
  });
}

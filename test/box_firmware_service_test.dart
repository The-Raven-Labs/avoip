import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:authenticav/services/box_firmware_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/box_firmware_fixtures.dart';

class Seen {
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final Uint8List body;
  Seen(this.method, this.url, this.headers, this.body);
  String get text => latin1.decode(body);
}

const _jobJson =
    '{"job_id":"j1","kind":"tx","expected_version":"A9.19.11",'
    '"devices":[{"device_id":"d1","ip":"10.0.0.5","name":"Lobby","state":"queued"},'
    '{"device_id":"d2","ip":"10.0.0.6","name":"","state":"queued"}]}';

({HttpBoxFirmwareService service, List<Seen> seen}) make(
  FutureOr<http.StreamedResponse> Function(Seen seen) answer, {
  Duration uploadTimeout = const Duration(minutes: 5),
}) {
  final seen = <Seen>[];
  final client = MockClient.streaming((request, body) async {
    final s = Seen(
      request.method,
      request.url,
      request.headers,
      await body.toBytes(),
    );
    seen.add(s);
    return answer(s);
  });
  return (
    service: HttpBoxFirmwareService(
      client: client,
      baseUrl: () => 'http://sc1.test:8000',
      uploadTimeout: uploadTimeout,
    ),
    seen: seen,
  );
}

http.StreamedResponse reply(int status, String body) => http.StreamedResponse(
  Stream.value(utf8.encode(body)),
  status,
  headers: const {'content-type': 'application/json'},
);

Future<FwJob> startTx(
  BoxFirmwareService s, {
  List<String> ids = const ['d1'],
  FirmwareFile? firmware,
  FirmwareFile? patch,
  bool noFirmware = false,
}) => s.start(
  kind: FirmwareKind.tx,
  expectedVersion: 'A9.19.11',
  deviceIds: ids,
  firmware: noFirmware ? null : (firmware ?? txFile()),
  patch: patch,
);

Future<Object?> startError(HttpBoxFirmwareService s) async {
  try {
    await startTx(s);
  } catch (e) {
    return e;
  }
  return null;
}

/// The bytes of the part named [field] in a multipart body.
Uint8List partBytes(Seen s, String field) {
  final boundary =
      RegExp(r'boundary=(.+)$').firstMatch(s.headers['content-type']!)!.group(1)!;
  final text = latin1.decode(s.body);
  final at = text.indexOf('name="$field"; filename=');
  expect(at, greaterThan(0), reason: 'no $field part');
  final start = text.indexOf('\r\n\r\n', at) + 4;
  final end = text.indexOf('\r\n--$boundary', start);
  return s.body.sublist(start, end);
}

void main() {
  group('the upload request', () {
    test('sends the documented fields, one device_ids per box', () async {
      final t = make((_) => reply(202, _jobJson));
      final job = await startTx(t.service, ids: const ['d1', 'd2', 'd3']);
      expect(job.jobId, 'j1');
      expect(job.devices, hasLength(2));
      expect(job.devices.first.state, FwDeviceState.queued);
      final s = t.seen.single;
      expect(s.method, 'POST');
      expect(s.url.toString(), 'http://sc1.test:8000/api/v1/firmware/updates');
      expect(
        s.headers['content-type'],
        startsWith('multipart/form-data; boundary='),
      );
      final text = s.text;
      expect(text, contains('name="kind"\r\n\r\ntx\r\n'));
      expect(text, contains('name="expected_version"\r\n\r\nA9.19.11\r\n'));
      expect(text, contains('name="device_ids"\r\n\r\nd1\r\n'));
      expect(text, contains('name="device_ids"\r\n\r\nd3\r\n'));
      expect('name="device_ids"'.allMatches(text), hasLength(3));
      expect(text, contains('name="file"; filename="webfwh.bin"'));
      expect(text, isNot(contains('name="patch"')));
    });

    test('the firmware and the patch arrive whole, each in its part', () async {
      final t = make((_) => reply(202, _jobJson));
      await startTx(t.service, patch: patchFile());
      final s = t.seen.single;
      expect(partBytes(s, 'file'), orderedEquals(txBytes));
      expect(partBytes(s, 'patch'), orderedEquals(patchBytes));
      expect(s.text, contains('name="patch"; filename="$patchName"'));
      final boundary =
          RegExp(
            r'boundary=(.+)$',
          ).firstMatch(s.headers['content-type']!)!.group(1)!;
      expect(s.text.endsWith('\r\n--$boundary--\r\n'), isTrue);
    });

    test('the patch alone is sent without a firmware part', () async {
      final t = make((_) => reply(202, _jobJson));
      await startTx(t.service, noFirmware: true, patch: patchFile());
      expect(t.seen.single.text, isNot(contains('name="file"')));
      expect(partBytes(t.seen.single, 'patch'), orderedEquals(patchBytes));
    });

    test('nothing is sent without a file', () async {
      final t = make((_) => reply(202, _jobJson));
      await expectLater(
        startTx(t.service, noFirmware: true),
        throwsA(isA<FirmwareFailure>()),
      );
      expect(t.seen, isEmpty);
    });

    test('an Rx update names the rx kind and its own file', () async {
      final t = make((_) => reply(202, _jobJson));
      await t.service.start(
        kind: FirmwareKind.rx,
        expectedVersion: 'A9.19.11',
        deviceIds: const ['d1'],
        firmware: rxFile(),
      );
      expect(t.seen.single.text, contains('name="kind"\r\n\r\nrx\r\n'));
      expect(t.seen.single.text, contains('filename="webfwc.bin"'));
    });

    test('a file name cannot break the request; the length is exact', () async {
      final r = FirmwareUploadRequest(
        Uri.parse('http://x/'),
        fields: const [MapEntry('kind', 'tx')],
        parts: [
          UploadPart('file', 'a"b\r\nc.bin', Uint8List(3)),
          UploadPart('patch', 'p.bin', Uint8List(2)),
        ],
      );
      final body = await r.finalize().toBytes();
      expect(body.length, r.contentLength);
      expect(latin1.decode(body), contains('filename="a_b__c.bin"'));
    });
  });

  group('answers to starting an update', () {
    test('202 gives the job', () async {
      final t = make((_) => reply(202, _jobJson));
      expect((await startTx(t.service)).kind, FirmwareKind.tx);
    });

    test('409 means another update is running', () async {
      final t = make(
        (_) => reply(409, '{"detail":"An update is already running"}'),
      );
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.busy);
      expect(e.message, contains('already running'));
      expect(e.statusCode, 409);
    });

    test('422 lists each reason (detail with objects)', () async {
      final t = make(
        (_) => reply(
          422,
          jsonEncode({
            'detail': [
              {'device_id': 'd1', 'ip': '10.0.0.5', 'reason': 'Box is offline'},
              {'name': 'Lobby', 'message': 'Wrong kind of box'},
              'The file is too old',
            ],
          }),
        ),
      );
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.rejected);
      expect(e.reasons, [
        '10.0.0.5: Box is offline',
        'Lobby: Wrong kind of box',
        'The file is too old',
      ]);
    });

    test('422 as a bare list of texts', () async {
      final t = make((_) => reply(422, '["one","two"]'));
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.reasons, ['one', 'two']);
    });

    test('422 with a plain-text detail', () async {
      final t = make((_) => reply(422, '{"detail":"Pick at least one box"}'));
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.reasons, ['Pick at least one box']);
    });

    test('422 in the usual validation shape names the field', () async {
      final t = make(
        (_) => reply(
          422,
          '{"detail":[{"loc":["body","device_ids"],"msg":"Field required","type":"missing"}]}',
        ),
      );
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.reasons, ['device_ids: Field required']);
    });

    test('422 that cannot be read still says something', () async {
      final t = make((_) => reply(422, '<html>oops</html>'));
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.rejected);
      expect(e.message, isNotEmpty);
    });

    test('404 means the feature is missing', () async {
      final t = make((_) => reply(404, '{"detail":"Not Found"}'));
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.unsupported);
      expect(e.message, contains('needs a software update'));
    });

    test('a server error is plain', () async {
      final t = make((_) => reply(500, 'Traceback (most recent call last)'));
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.other);
      expect(e.message, 'The controller answered 500.');
      expect(e.message, isNot(contains('Traceback')));
    });

    test('a 202 that is not a job is an error, not a crash', () async {
      final t = make((_) => reply(202, 'ok'));
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.other);
    });

    test('no answer in time is a time-out', () async {
      final t = make(
        (_) => Completer<http.StreamedResponse>().future,
        uploadTimeout: const Duration(milliseconds: 50),
      );
      final e = await startError(t.service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.timedOut);
    });

    test('a refused connection says the SC-1 cannot be reached', () async {
      final client = MockClient.streaming(
        (_, __) async => throw http.ClientException('no route'),
      );
      final service = HttpBoxFirmwareService(
        client: client,
        baseUrl: () => 'http://sc1.test:8000',
      );
      final e = await startError(service) as FirmwareFailure;
      expect(e.kind, FirmwareFailureKind.unreachable);
      expect(e.message, isNot(contains('no route')));
    });

    test('the default upload time-out is five minutes', () {
      expect(
        HttpBoxFirmwareService().uploadTimeout,
        const Duration(minutes: 5),
      );
    });
  });

  group('reading and stopping a job', () {
    test('current returns the job', () async {
      final t = make((_) => reply(200, _jobJson));
      final j = await t.service.current();
      expect(j!.jobId, 'j1');
      expect(t.seen.single.url.path, '/api/v1/firmware/updates/current');
    });

    test('current: a 404 on a controller without the feature', () async {
      final t = make((s) {
        if (s.url.path == '/openapi.json') {
          return reply(200, '{"paths":{"/health":{}}}');
        }
        return reply(404, '{"detail":"Not Found"}');
      });
      await expectLater(
        t.service.current(),
        throwsA(
          isA<FirmwareFailure>()
              .having((e) => e.kind, 'kind', FirmwareFailureKind.unsupported)
              .having(
                (e) => e.message,
                'message',
                'This SC-1 needs a software update before it can update box '
                    'firmware.',
              ),
        ),
      );
    });

    test('current: a 404 with no way to tell counts as missing', () async {
      final t = make((_) => reply(404, '{"detail":"Not Found"}'));
      await expectLater(
        t.service.current(),
        throwsA(
          isA<FirmwareFailure>().having(
            (e) => e.kind,
            'kind',
            FirmwareFailureKind.unsupported,
          ),
        ),
      );
    });

    test('current: a controller that has the feature and no job', () async {
      final t = make((s) {
        if (s.url.path == '/openapi.json') {
          return reply(200, '{"paths":{"/api/v1/firmware/updates":{}}}');
        }
        return reply(404, '{"detail":"Not Found"}');
      });
      expect(await t.service.current(), isNull);
    });

    test('current: a 404 with its own reason means no job', () async {
      final t = make((_) => reply(404, '{"detail":"No update has run"}'));
      expect(await t.service.current(), isNull);
      expect(t.seen, hasLength(1));
    });

    test('job: 404 means the SC-1 forgot it', () async {
      final t = make((_) => reply(404, '{"detail":"no such job"}'));
      await expectLater(
        t.service.job('j1'),
        throwsA(
          isA<FirmwareFailure>().having(
            (e) => e.kind,
            'kind',
            FirmwareFailureKind.notFound,
          ),
        ),
      );
    });

    test('job asks for the right address', () async {
      final t = make((_) => reply(200, _jobJson));
      await t.service.job('j 1');
      expect(t.seen.single.url.path, '/api/v1/firmware/updates/j%201');
    });

    test('cancel posts to the cancel address', () async {
      final t = make((_) => reply(200, '{}'));
      await t.service.cancel('j1');
      expect(t.seen.single.method, 'POST');
      expect(t.seen.single.url.path, '/api/v1/firmware/updates/j1/cancel');
    });

    test('cancel on a forgotten job says so', () async {
      final t = make((_) => reply(404, '{}'));
      await expectLater(
        t.service.cancel('j1'),
        throwsA(isA<FirmwareFailure>()),
      );
    });
  });
}

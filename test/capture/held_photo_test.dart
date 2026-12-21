import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/features/capture/models/batch_item.dart';
import 'package:gst_bill_app/features/capture/models/status_filter.dart';
import 'package:gst_bill_app/features/capture/models/upload_summary.dart';
import 'package:gst_bill_app/features/capture/presentation/capture_screen.dart';

/// Photos kept while the shop's service is locked (DAS-236): the server says
/// `failed` with `error.kind = subscription_expired`. They are drawn calm, as
/// "Waiting for renewal", with no Retry, and tapping one does not offer a read
/// that would only be refused.

http.Response _json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _row(int id, String status, {String? kind}) => {
      'job_id': id,
      'status': status,
      'source_image': '8/$id.jpg',
      'created_at': '2026-12-21T10:0$id:00Z',
      'issue_count': 0,
      // The uploads LIST carries the kind flat; the job detail nests it (see _nested).
      if (kind != null) 'error_kind': kind,
    };

Map<String, dynamic> _nested(int id, String status, {String? kind}) => {
      'job_id': id,
      'status': status,
      'source_image': '8/$id.jpg',
      'created_at': '2026-12-21T10:0$id:00Z',
      'issue_count': 0,
      if (kind != null) 'error': {'kind': kind, 'message': 'x'},
    };

class _Server {
  final requests = <String>[];
  MockClient get client => MockClient((req) async {
        final path = req.url.path;
        requests.add('${req.method} $path');
        if (req.method == 'GET' && path == '/folders') return _json([]);
        if (req.method == 'GET' && path == '/invoices/extract') {
          return _json({
            'jobs': [_row(7, 'failed', kind: 'subscription_expired'), _row(6, 'failed', kind: 'attempts_exhausted')],
            'next_before_id': null,
            'counts': {'root': {'failed': 2}},
          });
        }
        return http.Response('not found', 404);
      });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _ignoreOverflow() {
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed')) return;
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the server row', () {
    test('reads the error kind; only failed + subscription_expired is held', () {
      final held = UploadSummary.fromJson(_row(7, 'failed', kind: 'subscription_expired'));
      final failed = UploadSummary.fromJson(_row(6, 'failed', kind: 'attempts_exhausted'));
      final plain = UploadSummary.fromJson(_row(5, 'failed'));
      expect(held.errorKind, 'subscription_expired');
      expect(held.awaitingRenewal, isTrue);
      expect(failed.awaitingRenewal, isFalse);
      expect(plain.errorKind, isNull);
      expect(plain.awaitingRenewal, isFalse);
    });

    test('reads the nested shape too (the job detail / status answer): error.kind', () {
      final held = UploadSummary.fromJson(_nested(7, 'failed', kind: 'subscription_expired'));
      expect(held.errorKind, 'subscription_expired');
      expect(held.awaitingRenewal, isTrue);
      expect(UploadSummary.fromJson(_nested(6, 'failed', kind: 'attempts_exhausted')).awaitingRenewal, isFalse);
    });

    test('a held photo sits in the Failed box, and is no longer held once it is queued', () {
      expect(uploadCategory(UploadSummary.fromJson(_row(7, 'failed', kind: 'subscription_expired'))), 'failed');
      // After unlock the same job turns queued, working, done.
      final queued = UploadSummary.fromJson(_row(7, 'queued'));
      expect(queued.awaitingRenewal, isFalse);
      expect(uploadCategory(queued), 'working');
    });
  });

  group("this phone's own card", () {
    BatchItem failedHeld() => BatchItem(label: 'Bill', pages: [])
      ..sourceImages = ['8/7.jpg']
      ..lastJobId = 7
      ..markFailed('kept', awaitingRenewal: true);

    test('has no ↻, and the shop\'s list takes the bill over', () {
      final item = failedHeld();
      expect(item.canReprocess(choosing: false), isFalse);
      expect(item.isFinishedOnServer, isTrue);
    });

    test('an ordinary failed card still has its ↻ and is not handed over', () {
      final item = BatchItem(label: 'Bill', pages: [])
        ..sourceImages = ['8/7.jpg']
        ..lastJobId = 7
        ..markFailed('Qwen 400');
      expect(item.awaitingRenewal, isFalse);
      expect(item.canReprocess(choosing: false), isTrue);
      expect(item.isFinishedOnServer, isFalse);
    });

    test('the flag survives a restart and goes when the card fails for another reason', () {
      final item = failedHeld();
      final back = BatchItem.fromJson(item.toJson())!;
      expect(back.awaitingRenewal, isTrue);
      back.markFailed('something else');
      expect(back.awaitingRenewal, isFalse);
    });
  });

  testWidgets('held photos say Waiting for renewal, with no Retry; a normal failure keeps its Retry', (tester) async {
    _ignoreOverflow();
    final server = _Server();
    await http.runWithClient(() async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: CaptureScreen(onBatchFinished: () {}))));
      await _settle(tester);

      expect(find.text('Waiting for renewal'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      // One Retry (↻) button: the ordinary failure's.
      expect(find.byTooltip('Read this bill again'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('j:7')));
      await _settle(tester);
      expect(find.text('Kept safely. It will be read after renewal.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsNothing);
      expect(server.requests.where((r) => r.contains('/retry')), isEmpty);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 40));
    }, () => server.client);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/voice/presentation/voice_command_screen.dart';
import 'package:gst_bill_app/features/voice/presentation/voice_sale_screen.dart';
import 'package:gst_bill_app/features/voice/widgets/recording.dart';

/// The two recording screens, against a fake recorder (the `record` plugin's
/// channel) and a fake server (DAS-225: they had almost no tests).

const _recorderChannel = MethodChannel('com.llfbandit.record/messages');
const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');

/// Stands in for the phone's microphone: `start` writes the file, `stop` hands
/// its path back.
class _FakeMic {
  bool permission = true;
  bool refuseStart = false;
  final calls = <String>[];
  String? path;

  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map?) ?? const {};
    calls.add(call.method);
    switch (call.method) {
      case 'create':
        _quietEvents('com.llfbandit.record/events/${args['recorderId']}');
        return null;
      case 'hasPermission':
        return permission;
      case 'start':
        if (refuseStart) throw PlatformException(code: 'record', message: 'Session activation failed');
        path = args['path'] as String;
        File(path!).writeAsBytesSync([82, 73, 70, 70]);
        return null;
      case 'stop':
        return path;
      case 'isRecording':
      case 'isPaused':
        return false;
      default:
        return null;
    }
  }

  void _quietEvents(String name) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(EventChannel(name), MockStreamHandler.inline(onListen: (_, __) {}));
}

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _command(String message, {bool confirm = false, bool success = true}) => {
      'success': success,
      'intent': 'X',
      'requires_confirmation': confirm,
      if (confirm) 'confirmation_token': 'tok-1',
      'message': message,
    };

void main() {
  final api = ApiClient.instance;
  late _FakeMic mic;
  late Directory tmp;
  late List<http.Request> sent;
  late Future<http.Response> Function(http.Request) server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    api.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":8}')).replaceAll('=', '')}.s';
    api.voiceEnabledNotifier.value = true;
    mic = _FakeMic();
    tmp = Directory.systemTemp.createTempSync('voice_screens');
    sent = [];
    server = (_) async => _json({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_recorderChannel, mic.handle);
    messenger.setMockMethodCallHandler(_pathChannel, (_) async => tmp.path);
  });
  tearDown(() {
    api.token = null;
    api.voiceEnabledNotifier.value = true;
    tmp.deleteSync(recursive: true);
  });

  /// The recorder's files are real ones, so real time has to pass between
  /// frames for a read or a delete to finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  /// Runs [body] with every request answered by [server].
  Future<void> online(Future<void> Function() body) => http.runWithClient(
        body,
        () => MockClient((req) {
          sent.add(req);
          return server(req);
        }),
      );

  group('Voice sale', () {
    Object? popped;

    Future<void> open(WidgetTester tester, {int? appendTo}) async {
      popped = null;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => popped = await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => VoiceSaleScreen(appendToOrderId: appendTo))),
            child: const Text('open'),
          ),
        ),
      ));
      await tap(tester, find.text('open'));
    }

    Future<void> record(WidgetTester tester) async {
      await tap(tester, find.byType(MicButton));
      await tap(tester, find.text('Stop & review'));
    }

    testWidgets('without the microphone it says how to allow it, and records nothing', (tester) async {
      mic.permission = false;
      await online(() async {
        await open(tester);
        expect(find.text(kMicPermissionMessage), findsOneWidget);
        await tap(tester, find.byType(MicButton));
        expect(mic.calls, isNot(contains('start')));
      });
    });

    testWidgets('pause, resume, stop, send: the screen closes with the job and the file is gone', (tester) async {
      server = (_) async => _json({'job_id': 41});
      await online(() async {
        await open(tester);
        await tap(tester, find.byType(MicButton));
        await tap(tester, find.byType(MicButton));
        expect(find.textContaining('Paused at'), findsOneWidget);
        await tap(tester, find.byType(MicButton));
        expect(find.textContaining('Recording '), findsOneWidget);
        await tap(tester, find.text('Stop & review'));
        expect(mic.calls, containsAllInOrder(['start', 'pause', 'resume', 'stop']));
        expect(sent, isEmpty, reason: 'nothing leaves the phone before Send');

        await tap(tester, find.text('Send'));
        expect(popped, 41);
        expect(sent.single.url.path, endsWith('/voice-orders/parse-audio'));
        expect(sent.single.headers['Idempotency-Key'], isNotEmpty);
        expect(File(mic.path!).existsSync(), isFalse);
      });
    });

    testWidgets('a lost connection keeps the take, and Retry sends it under the same key', (tester) async {
      var attempts = 0;
      server = (_) async {
        if (++attempts == 1) throw http.ClientException('gone');
        return _json({'job_id': 5});
      };
      await online(() async {
        await open(tester);
        await record(tester);
        await tap(tester, find.text('Send'));
        expect(find.textContaining('Your recording is still here'), findsOneWidget);
        expect(File(mic.path!).existsSync(), isTrue);

        await tap(tester, find.text('Retry'));
        expect(popped, 5);
        expect(sent[1].headers['Idempotency-Key'], sent[0].headers['Idempotency-Key']);
      });
    });

    testWidgets('adding to an order names it, and says so when it is gone', (tester) async {
      server = (_) async => _json({'detail': 'no such order'}, 404);
      await online(() async {
        await open(tester, appendTo: 9);
        await record(tester);
        await tap(tester, find.text('Send'));
        expect(sent.single.url.queryParameters['voice_order_id'], '9');
        expect(find.text('This order is no longer available to add more to.'), findsOneWidget);
      });
    });

    testWidgets('voice switched off for the shop: the server\'s sentence, and the switch goes off', (tester) async {
      server = (_) async => _json({
            'detail': {'error': 'voice_disabled', 'message': 'Voice is off for your shop.'}
          }, 403);
      await online(() async {
        await open(tester);
        await record(tester);
        await tap(tester, find.text('Send'));
        expect(find.text('Voice is off for your shop.'), findsOneWidget);
        expect(api.voiceEnabledNotifier.value, isFalse);
      });
    });

    testWidgets('a microphone someone else holds is explained', (tester) async {
      mic.refuseStart = true;
      await online(() async {
        await open(tester);
        await tap(tester, find.byType(MicButton));
        expect(find.textContaining('something else may be using it'), findsOneWidget);
        expect(find.text('Stop & review'), findsNothing);
      });
    });

    testWidgets('leaving while recording stops the recorder and deletes the file', (tester) async {
      await online(() async {
        await open(tester);
        await tap(tester, find.byType(MicButton));
        final path = mic.path!;
        await tester.pageBack();
        await settle(tester);
        expect(mic.calls, containsAllInOrder(['stop', 'dispose']));
        expect(File(path).existsSync(), isFalse);
        expect(sent, isEmpty);
      });
    });
  });

  group('Voice command', () {
    Future<void> speak(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: VoiceCommandScreen()));
      await settle(tester);
      await tap(tester, find.byType(MicButton));
      await tap(tester, find.byType(MicButton));
    }

    testWidgets('stop sends the recording and shows the answer; the file is gone', (tester) async {
      server = (_) async => _json(_command('You have 12 strips.'));
      await online(() async {
        await speak(tester);
        expect(sent.single.url.path, endsWith('/voice-commands/audio'));
        expect(find.text('You have 12 strips.'), findsOneWidget);
        expect(File(mic.path!).existsSync(), isFalse);
      });
    });

    testWidgets('a delete asks first: Cancel sends nothing more', (tester) async {
      server = (_) async => _json(_command('Delete the sale?', confirm: true));
      await online(() async {
        await speak(tester);
        await tap(tester, find.text('Cancel'));
        expect(sent, hasLength(1));
      });
    });

    testWidgets('a delete asks first: Confirm sends the server\'s own token', (tester) async {
      server = (req) async => req.url.path.endsWith('/confirm')
          ? _json(_command('Deleted.'))
          : _json(_command('Delete the sale?', confirm: true));
      await online(() async {
        await speak(tester);
        await tap(tester, find.text('Confirm').last);
        expect(sent, hasLength(2));
        expect(jsonDecode(sent[1].body), {'confirmation_token': 'tok-1'});
        expect(find.text('Deleted.'), findsOneWidget);
      });
    });

    for (final (status, words) in [(409, 'That was already handled.'), (410, 'That confirmation expired')]) {
      testWidgets('confirming answered $status says so', (tester) async {
        server = (req) async => req.url.path.endsWith('/confirm')
            ? _json({'detail': 'x'}, status)
            : _json(_command('Delete the sale?', confirm: true));
        await online(() async {
          await speak(tester);
          await tap(tester, find.text('Confirm').last);
          expect(find.textContaining(words), findsOneWidget);
        });
      });
    }

    testWidgets('too many commands, and no connection, are said plainly', (tester) async {
      server = (_) async => _json({'detail': 'slow down'}, 429);
      await online(() async {
        await speak(tester);
        expect(find.textContaining('too quickly'), findsOneWidget);
        expect(File(mic.path!).existsSync(), isFalse);

        server = (_) async => throw http.ClientException('gone');
        await tap(tester, find.byType(MicButton));
        await tap(tester, find.byType(MicButton));
        expect(find.textContaining('Could not reach the server'), findsOneWidget);
      });
    });
  });
}

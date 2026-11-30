import 'package:chat_app/core/bootstrap/bootstrap.dart';
import 'package:chat_app/firebase_options.dart';
import 'package:chat_app/firebase_options_development.dart';
import 'package:chat_app/firebase_options_staging.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

class _RecordedEmulatorBinding {
  const _RecordedEmulatorBinding({
    required this.service,
    required this.rawHost,
    required this.effectiveHostOnAndroid,
    required this.port,
    required this.automaticHostMapping,
  });

  final String service;
  final String rawHost;
  final String effectiveHostOnAndroid;
  final int port;
  final bool automaticHostMapping;
}

String _simulateAndroidFlutterFireHostMapping(
  String host, {
  required bool automaticHostMapping,
}) {
  if (automaticHostMapping && (host == 'localhost' || host == '127.0.0.1')) {
    return '10.0.2.2';
  }
  return host;
}

class _FakeFirebaseAuth implements FirebaseAuth {
  _FakeFirebaseAuth(this.recordings);
  final List<_RecordedEmulatorBinding> recordings;

  @override
  Future<void> useAuthEmulator(
    String host,
    int port, {
    bool automaticHostMapping = true,
  }) async {
    recordings.add(
      _RecordedEmulatorBinding(
        service: 'auth',
        rawHost: host,
        effectiveHostOnAndroid: _simulateAndroidFlutterFireHostMapping(
          host,
          automaticHostMapping: automaticHostMapping,
        ),
        port: port,
        automaticHostMapping: automaticHostMapping,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseFirestore implements FirebaseFirestore {
  _FakeFirebaseFirestore(this.recordings);
  final List<_RecordedEmulatorBinding> recordings;

  @override
  void useFirestoreEmulator(
    String host,
    int port, {
    bool sslEnabled = false,
    bool automaticHostMapping = true,
  }) {
    recordings.add(
      _RecordedEmulatorBinding(
        service: 'firestore',
        rawHost: host,
        effectiveHostOnAndroid: _simulateAndroidFlutterFireHostMapping(
          host,
          automaticHostMapping: automaticHostMapping,
        ),
        port: port,
        automaticHostMapping: automaticHostMapping,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseDatabase implements FirebaseDatabase {
  _FakeFirebaseDatabase(this.recordings);
  final List<_RecordedEmulatorBinding> recordings;

  @override
  void useDatabaseEmulator(
    String host,
    int port, {
    bool automaticHostMapping = true,
  }) {
    recordings.add(
      _RecordedEmulatorBinding(
        service: 'database',
        rawHost: host,
        effectiveHostOnAndroid: _simulateAndroidFlutterFireHostMapping(
          host,
          automaticHostMapping: automaticHostMapping,
        ),
        port: port,
        automaticHostMapping: automaticHostMapping,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseStorage implements FirebaseStorage {
  _FakeFirebaseStorage(this.recordings);
  final List<_RecordedEmulatorBinding> recordings;

  @override
  Future<void> useStorageEmulator(
    String host,
    int port, {
    bool automaticHostMapping = true,
  }) async {
    recordings.add(
      _RecordedEmulatorBinding(
        service: 'storage',
        rawHost: host,
        effectiveHostOnAndroid: _simulateAndroidFlutterFireHostMapping(
          host,
          automaticHostMapping: automaticHostMapping,
        ),
        port: port,
        automaticHostMapping: automaticHostMapping,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseFunctions implements FirebaseFunctions {
  _FakeFirebaseFunctions(this.recordings);
  final List<_RecordedEmulatorBinding> recordings;

  @override
  void useFunctionsEmulator(
    String host,
    int port, {
    bool automaticHostMapping = true,
  }) {
    recordings.add(
      _RecordedEmulatorBinding(
        service: 'functions',
        rawHost: host,
        effectiveHostOnAndroid: _simulateAndroidFlutterFireHostMapping(
          host,
          automaticHostMapping: automaticHostMapping,
        ),
        port: port,
        automaticHostMapping: automaticHostMapping,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Environment Architecture & Isolation Tests', () {
    test('Production FirebaseOptions targets chat-app-28ac0 exclusively', () {
      expect(DefaultFirebaseOptions.android.projectId, 'chat-app-28ac0');
      expect(DefaultFirebaseOptions.android.messagingSenderId, '639830188590');
      expect(
        DefaultFirebaseOptions.android.storageBucket,
        'chat-app-28ac0.firebasestorage.app',
      );

      expect(DefaultFirebaseOptions.ios.projectId, 'chat-app-28ac0');
      expect(DefaultFirebaseOptions.ios.messagingSenderId, '639830188590');
      expect(DefaultFirebaseOptions.ios.iosBundleId, 'com.example.chatApp');
    });

    test(
      'Staging FirebaseOptions is unconfigured by default and fails closed',
      () {
        expect(DefaultFirebaseOptionsStaging.isConfigured, isFalse);

        expect(
          () => DefaultFirebaseOptionsStaging.currentPlatform,
          throwsA(isA<UnconfiguredStagingEnvironmentException>()),
        );
        expect(
          () => DefaultFirebaseOptionsStaging.android,
          throwsA(isA<UnconfiguredStagingEnvironmentException>()),
        );
        expect(
          () => DefaultFirebaseOptionsStaging.ios,
          throwsA(isA<UnconfiguredStagingEnvironmentException>()),
        );
      },
    );

    test(
      'Production options are completely independent of Staging options',
      () {
        expect(DefaultFirebaseOptions.android.projectId, 'chat-app-28ac0');
        expect(DefaultFirebaseOptions.ios.projectId, 'chat-app-28ac0');
        expect(
          DefaultFirebaseOptionsStaging.expectedProjectId,
          'study-buddy-54266',
        );
        expect(
          DefaultFirebaseOptionsStaging.expectedProjectNumber,
          '194789753908',
        );
      },
    );

    test(
      'Development FirebaseOptions targets demo-chatup exclusively on all platforms',
      () {
        expect(
          DefaultFirebaseOptionsDevelopment.demoProjectId,
          'demo-chatup',
        );
        expect(
          DefaultFirebaseOptionsDevelopment.android.projectId,
          'demo-chatup',
        );
        expect(
          DefaultFirebaseOptionsDevelopment.android.messagingSenderId,
          '100000000000',
        );
        expect(
          DefaultFirebaseOptionsDevelopment.android.storageBucket,
          'demo-chatup.appspot.com',
        );

        expect(
          DefaultFirebaseOptionsDevelopment.ios.projectId,
          'demo-chatup',
        );
        expect(
          DefaultFirebaseOptionsDevelopment.ios.messagingSenderId,
          '100000000000',
        );
        expect(
          DefaultFirebaseOptionsDevelopment.ios.iosBundleId,
          'com.example.chatApp.dev',
        );

        expect(
          DefaultFirebaseOptionsDevelopment.web.projectId,
          'demo-chatup',
        );
        expect(
          DefaultFirebaseOptionsDevelopment.web.authDomain,
          'demo-chatup.firebaseapp.com',
        );
      },
    );

    test(
      'Development options never match Production or Staging project identities',
      () {
        const devId = DefaultFirebaseOptionsDevelopment.demoProjectId;
        expect(devId, isNot(equals(DefaultFirebaseOptions.android.projectId)));
        expect(
          devId,
          isNot(equals(DefaultFirebaseOptionsStaging.expectedProjectId)),
        );

        const devSender = DefaultFirebaseOptionsDevelopment.demoProjectNumber;
        expect(
          devSender,
          isNot(equals(DefaultFirebaseOptions.android.messagingSenderId)),
        );
        expect(
          devSender,
          isNot(equals(DefaultFirebaseOptionsStaging.expectedProjectNumber)),
        );
      },
    );

    test(
      'Bootstrap.validateConfiguration rejects Production and Staging options when useEmulators is true',
      () {
        // Production Android
        expect(
          () => Bootstrap.validateConfiguration(
            options: DefaultFirebaseOptions.android,
            useEmulators: true,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains(
                'Local emulators cannot be configured with chat-app-28ac0 options',
              ),
            ),
          ),
        );

        // Production iOS
        expect(
          () => Bootstrap.validateConfiguration(
            options: DefaultFirebaseOptions.ios,
            useEmulators: true,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains(
                'Local emulators cannot be configured with chat-app-28ac0 options',
              ),
            ),
          ),
        );

        // Staging options
        const stagingMockOptions = FirebaseOptions(
          apiKey: 'mock-staging-key',
          appId: '1:194789753908:android:dummy',
          messagingSenderId: '194789753908',
          projectId: 'study-buddy-54266',
        );
        expect(
          () => Bootstrap.validateConfiguration(
            options: stagingMockOptions,
            useEmulators: true,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains(
                'Local emulators cannot be configured with study-buddy-54266 options',
              ),
            ),
          ),
        );
      },
    );

    test(
      'Bootstrap.validateConfiguration rejects demo options when useEmulators is false',
      () {
        expect(
          () => Bootstrap.validateConfiguration(
            options: DefaultFirebaseOptionsDevelopment.android,
            useEmulators: false,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains(
                'Demo project (demo-chatup) can only be executed with useEmulators: true',
              ),
            ),
          ),
        );
      },
    );

    test(
      'Bootstrap.validateConfiguration succeeds for valid isolated configurations',
      () {
        // Development demo options with emulators = true
        expect(
          () => Bootstrap.validateConfiguration(
            options: DefaultFirebaseOptionsDevelopment.android,
            useEmulators: true,
          ),
          returnsNormally,
        );

        expect(
          () => Bootstrap.validateConfiguration(
            options: DefaultFirebaseOptionsDevelopment.ios,
            useEmulators: true,
          ),
          returnsNormally,
        );

        // Production options with emulators = false
        expect(
          () => Bootstrap.validateConfiguration(
            options: DefaultFirebaseOptions.android,
            useEmulators: false,
          ),
          returnsNormally,
        );
      },
    );

    group('Emulator Host Resolution & ADB Reverse Support Tests', () {
      test('Android emulator default host remains 10.0.2.2', () {
        final host = Bootstrap.resolveEmulatorHost(
          platform: TargetPlatform.android,
          isWeb: false,
        );
        expect(host, '10.0.2.2');
      });

      test('Physical Android override selects 127.0.0.1 for ADB Reverse', () {
        final host = Bootstrap.resolveEmulatorHost(
          overrideHost: '127.0.0.1',
          platform: TargetPlatform.android,
          isWeb: false,
        );
        expect(host, '127.0.0.1');
      });

      test('Windows desktop default host remains localhost', () {
        final host = Bootstrap.resolveEmulatorHost(
          platform: TargetPlatform.windows,
          isWeb: false,
        );
        expect(host, 'localhost');
      });

      test('Web default host remains localhost', () {
        final host = Bootstrap.resolveEmulatorHost(
          platform: TargetPlatform.android,
          isWeb: true,
        );
        expect(host, 'localhost');
      });

      test('Valid LAN IPv4 address is accepted as emulator host', () {
        final host = Bootstrap.resolveEmulatorHost(
          overrideHost: '192.168.1.100',
          platform: TargetPlatform.android,
          isWeb: false,
        );
        expect(host, '192.168.1.100');
      });

      test(
        'Permits localhost, loopback (127.0.0.0/8), and private IPv4 ranges',
        () {
          const validHosts = [
            'localhost',
            '127.0.0.1',
            '127.255.255.254',
            '10.0.0.1',
            '10.0.2.2',
            '10.255.255.254',
            '172.16.0.1',
            '172.20.10.5',
            '172.31.255.254',
            '192.168.0.1',
            '192.168.255.254',
          ];

          for (final candidate in validHosts) {
            expect(
              Bootstrap.resolveEmulatorHost(
                overrideHost: candidate,
                platform: TargetPlatform.android,
                isWeb: false,
              ),
              candidate,
              reason:
                  'Expected $candidate to be accepted as local/private emulator host',
            );
          }
        },
      );

      test(
        'Rejects public, link-local, and out-of-range private IPv4 addresses',
        () {
          const rejectedPublicAndNonPrivateHosts = [
            '8.8.8.8',
            '1.1.1.1',
            '172.15.255.255',
            '172.15.0.1',
            '172.32.0.1',
            '172.32.255.255',
            '169.254.169.254',
            '169.254.1.1',
            '192.167.1.1',
            '192.169.1.1',
            '11.0.0.1',
            '0.0.0.0',
            '224.0.0.1',
          ];

          for (final candidate in rejectedPublicAndNonPrivateHosts) {
            expect(
              () => Bootstrap.resolveEmulatorHost(overrideHost: candidate),
              throwsA(
                isA<StateError>().having(
                  (e) => e.message,
                  'message',
                  contains('not an allowed local or private IPv4 address'),
                ),
              ),
              reason: 'Expected $candidate to be rejected',
            );
          }
        },
      );

      test('Rejects malformed IPv4 addresses and invalid octet formats', () {
        const invalidOctetHosts = [
          '300.1.1.1',
          '192.168.256.1',
          '010.0.0.1',
          '127.00.0.1',
        ];

        for (final candidate in invalidOctetHosts) {
          expect(
            () => Bootstrap.resolveEmulatorHost(overrideHost: candidate),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('invalid IPv4 octets'),
              ),
            ),
            reason: 'Expected $candidate to fail octet validation',
          );
        }

        const unsupportedFormats = [
          '192.168.1',
          '192.168.1.1.1',
          '192.168.-1.1',
        ];

        for (final candidate in unsupportedFormats) {
          expect(
            () => Bootstrap.resolveEmulatorHost(overrideHost: candidate),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('is unsupported'),
              ),
            ),
            reason: 'Expected $candidate to be rejected as unsupported format',
          );
        }
      });

      test('Empty or whitespace emulator host override fails closed', () {
        expect(
          () => Bootstrap.resolveEmulatorHost(overrideHost: ''),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('is empty'),
            ),
          ),
        );

        expect(
          () => Bootstrap.resolveEmulatorHost(overrideHost: '   '),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('is empty'),
            ),
          ),
        );
      });

      test('Invalid emulator host overrides fail closed', () {
        // Overrides with URL scheme
        expect(
          () => Bootstrap.resolveEmulatorHost(overrideHost: 'http://127.0.0.1'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('without scheme'),
            ),
          ),
        );

        // Overrides with port
        expect(
          () => Bootstrap.resolveEmulatorHost(overrideHost: '127.0.0.1:8080'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('or port'),
            ),
          ),
        );

        // Overrides targeting production or staging identifiers
        expect(
          () => Bootstrap.resolveEmulatorHost(
            overrideHost: Bootstrap.productionProjectId,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot target production'),
            ),
          ),
        );

        expect(
          () => Bootstrap.resolveEmulatorHost(
            overrideHost: Bootstrap.stagingProjectId,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot target production'),
            ),
          ),
        );

        // Cloud domain names
        expect(
          () => Bootstrap.resolveEmulatorHost(
            overrideHost: 'firebase.googleapis.com',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('cannot target production'),
            ),
          ),
        );

        // Arbitrary invalid hostnames
        expect(
          () => Bootstrap.resolveEmulatorHost(
            overrideHost: 'invalid host name!',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('is unsupported'),
            ),
          ),
        );

        // Invalid IPv4 octets (> 255)
        expect(
          () => Bootstrap.resolveEmulatorHost(
            overrideHost: '300.1.1.1',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('invalid IPv4 octets'),
            ),
          ),
        );
      });
    });

    group('Firebase SDK Client Emulator Binding Tests', () {
      test(
        'Physical Android with 127.0.0.1 override passes 127.0.0.1 unchanged and disables automaticHostMapping on all 5 clients',
        () async {
          final recordings = <_RecordedEmulatorBinding>[];

          await Bootstrap.configureEmulators(
            emulatorHost: '127.0.0.1',
            platform: TargetPlatform.android,
            isWeb: false,
            auth: _FakeFirebaseAuth(recordings),
            firestore: _FakeFirebaseFirestore(recordings),
            database: _FakeFirebaseDatabase(recordings),
            storage: _FakeFirebaseStorage(recordings),
            functions: _FakeFirebaseFunctions(recordings),
          );

          expect(recordings, hasLength(5));
          expect(
            recordings.map((r) => '${r.service}:${r.port}').toList(),
            [
              'auth:9099',
              'firestore:8080',
              'database:9000',
              'storage:9199',
              'functions:5001',
            ],
          );
          for (final binding in recordings) {
            expect(
              binding.rawHost,
              '127.0.0.1',
              reason: '${binding.service} must receive 127.0.0.1 unchanged',
            );
            expect(
              binding.automaticHostMapping,
              isFalse,
              reason:
                  '${binding.service} must disable FlutterFire automaticHostMapping to prevent 10.0.2.2 rewrite',
            );
            expect(
              binding.effectiveHostOnAndroid,
              '127.0.0.1',
              reason:
                  '${binding.service} effective host on Android must stay 127.0.0.1',
            );
          }
        },
      );

      test(
        'AVD without override binds all 5 clients to 10.0.2.2 with automaticHostMapping disabled',
        () async {
          final recordings = <_RecordedEmulatorBinding>[];

          await Bootstrap.configureEmulators(
            platform: TargetPlatform.android,
            isWeb: false,
            auth: _FakeFirebaseAuth(recordings),
            firestore: _FakeFirebaseFirestore(recordings),
            database: _FakeFirebaseDatabase(recordings),
            storage: _FakeFirebaseStorage(recordings),
            functions: _FakeFirebaseFunctions(recordings),
          );

          expect(recordings, hasLength(5));
          for (final binding in recordings) {
            expect(binding.rawHost, '10.0.2.2');
            expect(binding.effectiveHostOnAndroid, '10.0.2.2');
            expect(binding.automaticHostMapping, isFalse);
          }
        },
      );

      test(
        'Windows desktop without override binds all 5 clients to localhost unchanged',
        () async {
          final recordings = <_RecordedEmulatorBinding>[];

          await Bootstrap.configureEmulators(
            platform: TargetPlatform.windows,
            isWeb: false,
            auth: _FakeFirebaseAuth(recordings),
            firestore: _FakeFirebaseFirestore(recordings),
            database: _FakeFirebaseDatabase(recordings),
            storage: _FakeFirebaseStorage(recordings),
            functions: _FakeFirebaseFunctions(recordings),
          );

          expect(recordings, hasLength(5));
          for (final binding in recordings) {
            expect(binding.rawHost, 'localhost');
            expect(binding.automaticHostMapping, isFalse);
          }
        },
      );

      test(
        'Invalid emulator host fails closed before configuring any Firebase client',
        () async {
          final recordings = <_RecordedEmulatorBinding>[];

          await expectLater(
            Bootstrap.configureEmulators(
              emulatorHost: 'http://127.0.0.1',
              platform: TargetPlatform.android,
              isWeb: false,
              auth: _FakeFirebaseAuth(recordings),
              firestore: _FakeFirebaseFirestore(recordings),
              database: _FakeFirebaseDatabase(recordings),
              storage: _FakeFirebaseStorage(recordings),
              functions: _FakeFirebaseFunctions(recordings),
            ),
            throwsA(isA<StateError>()),
          );

          expect(recordings, isEmpty);
        },
      );
    });

    group('Sentry Privacy & Isolation Configuration Tests', () {
      test(
        'Sentry disables default PII transmission and configures sampling',
        () {
          final prodOptions = SentryFlutterOptions();
          Bootstrap.configureSentryOptions(
            prodOptions,
            environment: 'production',
            isDebug: false,
          );

          expect(prodOptions.environment, 'production');
          expect(prodOptions.sendDefaultPii, isFalse);
          expect(prodOptions.tracesSampleRate, 0.1);
          expect(prodOptions.replay.onErrorSampleRate, 1.0);
          expect(prodOptions.replay.sessionSampleRate, 0.1);

          final debugOptions = SentryFlutterOptions();
          Bootstrap.configureSentryOptions(
            debugOptions,
            environment: 'production',
            isDebug: true,
          );
          expect(debugOptions.sendDefaultPii, isFalse);
          expect(debugOptions.tracesSampleRate, 1.0);
        },
      );

      test(
        'Sentry stays strictly disabled for development and emulator runs',
        () {
          expect(
            Bootstrap.shouldEnableSentry(
              environment: 'development',
              useEmulators: true,
            ),
            isFalse,
          );
          expect(
            Bootstrap.shouldEnableSentry(
              environment: 'development',
            ),
            isFalse,
          );
          expect(
            Bootstrap.shouldEnableSentry(
              environment: 'production',
              useEmulators: true,
            ),
            isFalse,
          );
          expect(
            Bootstrap.shouldEnableSentry(
              environment: 'production',
              firebaseOptions: DefaultFirebaseOptionsDevelopment.android,
            ),
            isFalse,
          );
          expect(
            Bootstrap.shouldEnableSentry(
              environment: 'production',
              firebaseOptions: DefaultFirebaseOptions.android,
            ),
            isTrue,
          );
        },
      );
    });
  });
}

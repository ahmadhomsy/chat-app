import 'dart:async';
import 'package:bloc/bloc.dart';
import 'package:chat_app/core/helpers/bloc_obs.dart';
import 'package:chat_app/core/services/notification_service.dart';
import 'package:chat_app/core/services/presence_service.dart';
import 'package:chat_app/firebase_options.dart';
import 'package:chat_app/firebase_options_development.dart';
import 'package:chat_app/injection_container.dart' as di;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get_storage/get_storage.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

class Bootstrap {
  static const String productionProjectId = 'chat-app-28ac0';
  static const String stagingProjectId = 'study-buddy-54266';
  static const String demoProjectId = 'demo-chatup';

  /// Resolves the local Firebase Emulator host address.
  ///
  /// Expected behavior:
  /// 1. Android Virtual Device with no override: defaults to '10.0.2.2'.
  /// 2. Physical Android device via USB ADB Reverse: uses '127.0.0.1' when
  ///    explicitly supplied via `FIREBASE_EMULATOR_HOST` dart-define or [overrideHost].
  /// 3. Windows desktop / other platforms: defaults to 'localhost'.
  /// 4. Rejects unsupported, empty, malformed, or production/staging overrides.
  static String resolveEmulatorHost({
    String? overrideHost,
    TargetPlatform? platform,
    bool? isWeb,
  }) {
    final effectivePlatform = platform ?? defaultTargetPlatform;
    final effectiveIsWeb = isWeb ?? kIsWeb;
    final rawOverride =
        overrideHost ??
        (const bool.hasEnvironment('FIREBASE_EMULATOR_HOST')
            ? const String.fromEnvironment('FIREBASE_EMULATOR_HOST')
            : null);

    if (rawOverride != null) {
      final trimmed = rawOverride.trim();
      if (trimmed.isEmpty) {
        throw StateError(
          'FATAL: FIREBASE_EMULATOR_HOST was provided but is empty. '
          'Provide a valid local IP/host (e.g. 127.0.0.1 for physical device with adb reverse, or 10.0.2.2 for AVD).',
        );
      }
      _validateEmulatorHost(trimmed);
      return trimmed;
    }

    if (effectivePlatform == TargetPlatform.android && !effectiveIsWeb) {
      return '10.0.2.2';
    }
    return 'localhost';
  }

  static void _validateEmulatorHost(String host) {
    if (host.isEmpty) {
      throw StateError(
        'FATAL: FIREBASE_EMULATOR_HOST cannot be empty. '
        'Supply a valid local host such as 127.0.0.1 for adb reverse or 10.0.2.2 for AVD.',
      );
    }

    if (host.contains('/') || host.contains(':')) {
      throw StateError(
        'FATAL: FIREBASE_EMULATOR_HOST "$host" is invalid. '
        'Provide only the hostname or IP without scheme (http://) or port.',
      );
    }

    final lower = host.toLowerCase();
    if (lower == productionProjectId ||
        lower == stagingProjectId ||
        lower.contains('firebase') ||
        lower.contains('google') ||
        lower.contains('appspot')) {
      throw StateError(
        'FATAL: FIREBASE_EMULATOR_HOST cannot target production, staging, or cloud services ("$host"). '
        'Failing closed to prevent connecting to cloud resources.',
      );
    }

    if (lower == 'localhost') {
      return;
    }

    final ipv4Regex = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
    final match = ipv4Regex.firstMatch(host);
    if (match == null) {
      throw StateError(
        'FATAL: FIREBASE_EMULATOR_HOST "$host" is unsupported. '
        'Must be localhost or a local/private IPv4 address '
        '(127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16).',
      );
    }

    final octets = <int>[];
    for (var i = 1; i <= 4; i++) {
      final part = match.group(i)!;
      if (part.length > 1 && part.startsWith('0')) {
        throw StateError(
          'FATAL: FIREBASE_EMULATOR_HOST "$host" contains invalid IPv4 octets.',
        );
      }
      final octet = int.tryParse(part);
      if (octet == null || octet < 0 || octet > 255) {
        throw StateError(
          'FATAL: FIREBASE_EMULATOR_HOST "$host" contains invalid IPv4 octets.',
        );
      }
      octets.add(octet);
    }

    final first = octets[0];
    final second = octets[1];
    final isLoopback = first == 127;
    final isPrivate10 = first == 10;
    final isPrivate172 = first == 172 && second >= 16 && second <= 31;
    final isPrivate192 = first == 192 && second == 168;

    if (!isLoopback && !isPrivate10 && !isPrivate172 && !isPrivate192) {
      throw StateError(
        'FATAL: FIREBASE_EMULATOR_HOST "$host" is not an allowed local or private IPv4 address. '
        'Only localhost, 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, and 192.168.0.0/16 are permitted.',
      );
    }
  }

  /// Validates that emulator and cloud environments are strictly segregated.
  /// Rejects production and staging options when useEmulators is true.
  /// Rejects demo options when useEmulators is false.
  static void validateConfiguration({
    required FirebaseOptions options,
    required bool useEmulators,
  }) {
    if (useEmulators) {
      if (options.projectId != demoProjectId) {
        throw StateError(
          'FATAL: Local emulators cannot be configured with ${options.projectId} options. '
          'Development emulator environment must target demo project ($demoProjectId) to prevent accidental cloud resource access or billing.',
        );
      }
    } else {
      if (options.projectId == demoProjectId) {
        throw StateError(
          'FATAL: Demo project ($demoProjectId) can only be executed with useEmulators: true.',
        );
      }
    }
  }

  @visibleForTesting
  static bool shouldEnableSentry({
    required String environment,
    bool useEmulators = false,
    FirebaseOptions? firebaseOptions,
  }) {
    if (useEmulators) return false;
    if (environment.trim().toLowerCase() == 'development') return false;
    if (firebaseOptions?.projectId == demoProjectId) return false;
    return true;
  }

  @visibleForTesting
  static void configureSentryOptions(
    SentryFlutterOptions options, {
    required String environment,
    required bool isDebug,
  }) {
    options
      ..dsn = const String.fromEnvironment(
        'SENTRY_DSN',
        defaultValue:
            'https://db12f50d88fb737a2f87801a94d83323@o4512486795575296.ingest.de.sentry.io/4512486848331856',
      )
      ..environment = environment
      // Keep default PII collection disabled to avoid leaking user emails, IPs, or chat metadata
      ..sendDefaultPii = false
      // Tracing: sample 100% locally/debug, 10% in production
      ..tracesSampleRate = isDebug ? 1.0 : 0.1
      // Session replay sampling
      ..replay.onErrorSampleRate = 1.0
      ..replay.sessionSampleRate = 0.1;
  }

  static Future<void> runWithSentry({
    required String environment,
    required Widget app,
    FirebaseOptions? firebaseOptions,
    bool useEmulators = false,
    String? emulatorHost,
  }) async {
    // Local portfolio development / emulator mode must strictly skip Sentry telemetry
    if (!shouldEnableSentry(
      environment: environment,
      useEmulators: useEmulators,
      firebaseOptions: firebaseOptions,
    )) {
      WidgetsFlutterBinding.ensureInitialized();
      await init(
        firebaseOptions: firebaseOptions,
        useEmulators: useEmulators,
        emulatorHost: emulatorHost,
      );
      Bloc.observer = di.sl<MyBlocObserver>();
      runApp(app);
      return;
    }

    await SentryFlutter.init(
      (options) => configureSentryOptions(
        options,
        environment: environment,
        isDebug: kDebugMode,
      ),
      appRunner: () async {
        WidgetsFlutterBinding.ensureInitialized();
        await init(
          firebaseOptions: firebaseOptions,
          useEmulators: useEmulators,
          emulatorHost: emulatorHost,
        );
        Bloc.observer = di.sl<MyBlocObserver>();
        runApp(
          SentryWidget(
            child: app,
          ),
        );
      },
    );
  }

  static Future<void> init({
    FirebaseOptions? firebaseOptions,
    bool useEmulators = false,
    String? emulatorHost,
  }) async {
    final options =
        firebaseOptions ??
        (useEmulators
            ? DefaultFirebaseOptionsDevelopment.currentPlatform
            : DefaultFirebaseOptions.currentPlatform);

    validateConfiguration(options: options, useEmulators: useEmulators);

    // Pre-validate emulator host in emulator mode before initializing Firebase
    if (useEmulators) {
      resolveEmulatorHost(overrideHost: emulatorHost);
    }

    await ScreenUtil.ensureScreenSize();
    await Firebase.initializeApp(
      options: options,
    );

    // Verify initialized Firebase App project ID matches demo-chatup in emulator mode
    if (useEmulators) {
      final initializedProjectId = Firebase.app().options.projectId;
      if (initializedProjectId != demoProjectId) {
        throw StateError(
          'FATAL: Initialized Firebase app has project ID "$initializedProjectId", '
          'expected "$demoProjectId". Failing closed.',
        );
      }
      await configureEmulators(emulatorHost: emulatorHost);
    }

    await GetStorage.init();
    await di.init();

    // Initialize presence and notification services
    di.sl<PresenceService>().initialize();

    // In development/emulator mode, isolate external push notification integrations
    if (!useEmulators) {
      unawaited(di.sl<NotificationService>().initialize());
    } else {
      debugPrint(
        '[Bootstrap] Push notifications disabled in development emulator mode.',
      );
    }
  }

  /// Configures all five Firebase SDK clients to target the resolved local
  /// emulator host.
  ///
  /// Explicitly passes `automaticHostMapping: false` to prevent FlutterFire's
  /// Android helper from silently rewriting explicit hosts such as `127.0.0.1`
  /// (used with USB `adb reverse`) back to `10.0.2.2`.
  ///
  /// Note: This configures local SDK emulator targets only and does not claim
  /// or verify active network connectivity.
  @visibleForTesting
  static Future<void> configureEmulators({
    String? emulatorHost,
    TargetPlatform? platform,
    bool? isWeb,
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    FirebaseDatabase? database,
    FirebaseStorage? storage,
    FirebaseFunctions? functions,
  }) async {
    final host = resolveEmulatorHost(
      overrideHost: emulatorHost,
      platform: platform,
      isWeb: isWeb,
    );
    final authClient = auth ?? FirebaseAuth.instance;
    final firestoreClient = firestore ?? FirebaseFirestore.instance;
    final databaseClient = database ?? FirebaseDatabase.instance;
    final storageClient = storage ?? FirebaseStorage.instance;
    final functionsClient = functions ?? FirebaseFunctions.instance;

    try {
      debugPrint(
        '[Bootstrap] Configuring local Firebase Emulator SDK targets at $host '
        '(automaticHostMapping: false)...',
      );
      debugPrint(
        '[Bootstrap] Binding Auth Emulator client to $host:9099 '
        '(automaticHostMapping: false)...',
      );
      await authClient.useAuthEmulator(
        host,
        9099,
        automaticHostMapping: false,
      );
      debugPrint(
        '[Bootstrap] Binding Firestore Emulator client to $host:8080 '
        '(automaticHostMapping: false)...',
      );
      firestoreClient.useFirestoreEmulator(
        host,
        8080,
        automaticHostMapping: false,
      );
      debugPrint(
        '[Bootstrap] Binding Database Emulator client to $host:9000 '
        '(automaticHostMapping: false)...',
      );
      databaseClient.useDatabaseEmulator(
        host,
        9000,
        automaticHostMapping: false,
      );
      debugPrint(
        '[Bootstrap] Binding Storage Emulator client to $host:9199 '
        '(automaticHostMapping: false)...',
      );
      await storageClient.useStorageEmulator(
        host,
        9199,
        automaticHostMapping: false,
      );
      debugPrint(
        '[Bootstrap] Binding Functions Emulator client to $host:5001 '
        '(automaticHostMapping: false)...',
      );
      functionsClient.useFunctionsEmulator(
        host,
        5001,
        automaticHostMapping: false,
      );
      debugPrint(
        '[Bootstrap] Configured all five Firebase SDK clients to target '
        'emulator host $host (SDK configuration completed; network connectivity '
        'not yet tested).',
      );
    } catch (e, stack) {
      debugPrint(
        '[Bootstrap] FATAL: Failed to configure Firebase Emulators: $e\n$stack',
      );
      throw StateError(
        'FATAL: Development environment failed to bind to local Firebase Emulators at $host: $e. '
        'Failing closed to prevent connecting to Production.',
      );
    }
  }
}

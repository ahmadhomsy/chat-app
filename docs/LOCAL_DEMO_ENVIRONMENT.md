# ChatUp — Local Portfolio Demo Environment (Zero Billing)

## Overview

This guide provides instructions for setting up and running a completely isolated, zero-cost demonstration environment for **ChatUp** using the **Firebase Local Emulator Suite**.

ChatUp is configured to run fully offline for portfolio demonstrations and local evaluations:
- **Zero Blaze Plan Requirement**: Runs 100% locally on the free emulator suite.
- **Zero Billing Impact**: No credit card, billing account, or cloud resource consumption required.
- **Strict Environment Isolation**: Uses dedicated offline project ID `demo-chatup`, preventing any network traffic or credentials from touching Production (`chat-app-28ac0`) or Staging (`study-buddy-54266`).
- **Telemetry Isolation**: Sentry telemetry, session replay, and push notifications are completely disabled in development emulator mode.
- **Initial Portfolio Scope**: Text-only 1-on-1 messaging, group messaging, real-time presence, user search, and authentication.

---

## 🛠️ Required Tooling

Ensure your Windows workstation meets the following prerequisites:

| Tool | Recommended Version | Verification Command | Notes |
|---|---|---|---|
| **Flutter SDK** | `3.41.9` (stable) | `flutter --version` | Framework runtime |
| **Dart SDK** | Included with Flutter | `dart --version` | Programming language runtime |
| **Node.js** | `v22.x` | `node -v` | Required for Cloud Functions runtime (`functions/package.json` targets Node 22) |
| **Java JDK** | `21` or `22` (Temurin / Oracle) | `java -version` | Required by Firebase Local Emulator Suite |
| **Firebase CLI** | `15.2.1` | `firebase --version` | Install via `npm install -g firebase-tools@15.2.1` |
| **Android Studio / SDK** | API 34+ | `flutter doctor` | Android Virtual Device (AVD) & ADB management |

### 💡 Switching from Node.js 24 to Node.js 22 on Windows

If your workstation defaults to Node.js 24 (or another version), switch to Node.js 22 for Cloud Functions using either method:

#### Option A: Using NVM for Windows (Recommended)
1. Install NVM for Windows via winget:
   ```powershell
   winget install CoreyButler.NVMforWindows
   ```
2. Open a new PowerShell terminal and install/use Node 22:
   ```powershell
   nvm install 22.14.0
   nvm use 22.14.0
   ```
3. Confirm with `node -v` (should output `v22.14.0`).

#### Option B: Standalone Zip (No Administrator Privileges Required)
1. Download the official Windows 64-bit binary zip from Node.js (`v22.14.0`):
   https://nodejs.org/dist/v22.14.0/node-v22.14.0-win-x64.zip
2. Extract the archive to `C:\tools\node-v22.14.0`.
3. In your current PowerShell session, prepend it to your path:
   ```powershell
   $env:PATH = "C:\tools\node-v22.14.0;$env:PATH"
   node -v
   ```

---

## 📐 Architecture & Port Allocation

The Local Demo Environment uses dedicated local ports mapped in `firebase.json`:

| Service | Port | Host (Host OS / ADB Reverse) | Host (Android AVD) | Description |
|---|---|---|---|---|
| **Authentication** | `9099` | `127.0.0.1:9099` | `10.0.2.2:9099` | Local account creation, email verification |
| **Cloud Firestore** | `8080` | `127.0.0.1:8080` | `10.0.2.2:8080` | User profiles, chats, messages |
| **Realtime Database** | `9000` | `127.0.0.1:9000` | `10.0.2.2:9000` | Multi-device online presence |
| **Cloud Functions** | `5001` | `127.0.0.1:5001` | `10.0.2.2:5001` | Server search, presence aggregation |
| **Cloud Storage** | `9199` | `127.0.0.1:9199` | `10.0.2.2:9199` | Local mock bucket (`demo-chatup.appspot.com`) |
| **Emulator Suite UI** | `4000` | `http://127.0.0.1:4000` | N/A | Interactive web console to view data |

---

## 🚀 Step-by-Step Local Run Instructions (Windows PowerShell)

### 1. Verify or Regenerate Development Google Services Configuration

`android/app/src/development/google-services.json` is committed with offline `demo-chatup` dummy credentials (`com.example.chat_app.dev`). If you ever need to regenerate it from `android/app/src/development/google-services.json.template`, run:

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\generate_development_google_services.ps1
```

### 2. Install Dependencies & Build Cloud Functions

Ensure JDK 21/22 and Node 22 are on your `PATH`, then compile the TypeScript functions:

```powershell
# Example if JAVA_HOME is not set globally (adjust path to your installed JDK 21/22):
# $env:JAVA_HOME = "C:\Program Files\Eclipse Adoptium\jdk-21.0.13.1-hotspot"
# $env:PATH = "$env:JAVA_HOME\bin;$env:PATH"

cd functions
npm install
npm run build
cd ..
```

### 3. Start Firebase Local Emulator Suite

Launch the emulator suite targeting the offline demo project `demo-chatup`:

```powershell
firebase emulators:start --project demo-chatup
```

Alternatively, from the `functions` directory:
```powershell
npm run emulators:demo
```

> [!TIP]
> To preserve emulator state across restarts during long demonstration sessions, you can optionally supply an export directory:
> ```powershell
> firebase emulators:start --project demo-chatup --import=./emulator-data --export-on-exit
> ```

Open `http://127.0.0.1:4000` in your web browser to view the **Firebase Emulator Suite UI**.

### 4. Target Devices: AVDs & Physical Android Devices

#### Option A: Android Virtual Devices (AVDs)
For interactive demonstration of real-time messaging across two virtual devices:
1. Open Android Studio → **Device Manager**.
2. Start two virtual devices (e.g., `Pixel_7_API_34` and `Pixel_6_API_34`).
3. Verify connected devices in PowerShell:
   ```powershell
   flutter devices
   ```

#### Option B: Physical Android Device via USB (ADB Reverse)
A physical Android device cannot resolve `10.0.2.2` (the special loopback alias exclusive to Android Virtual Device emulators). To route traffic from the phone to the Firebase Emulator Suite on your host PC, use **ADB Reverse Port Forwarding** over USB:

1. Connect the phone to your PC via USB cable with **USB Debugging** enabled in Developer Options.
2. Verify the phone is detected by ADB:
   ```powershell
   adb devices
   ```
3. Forward all emulator ports from the device to the host PC:
   ```powershell
   adb reverse tcp:9099 tcp:9099
   adb reverse tcp:8080 tcp:8080
   adb reverse tcp:9000 tcp:9000
   adb reverse tcp:9199 tcp:9199
   adb reverse tcp:5001 tcp:5001
   adb reverse --list
   ```
   > [!IMPORTANT]
   > Keep the Firebase Emulator Suite running on the host PC and the phone connected via USB debugging throughout the session.

4. Launch the Flutter app on your physical device supplying `--dart-define=FIREBASE_EMULATOR_HOST=127.0.0.1`:
   ```powershell
   flutter run --flavor development -t lib/main_development.dart -d <DEVICE_ID> --dart-define=FIREBASE_EMULATOR_HOST=127.0.0.1
   ```

### 5. Run the Flutter App in Development Flavor

**For Android Virtual Devices (AVD):**
In terminal window 1 (Device A):
```powershell
flutter run -d <DEVICE_ID_1> --flavor development -t lib/main_development.dart
```

In terminal window 2 (Device B):
```powershell
flutter run -d <DEVICE_ID_2> --flavor development -t lib/main_development.dart
```

**For Physical Android Device (USB ADB Reverse):**
```powershell
flutter run -d <DEVICE_ID> --flavor development -t lib/main_development.dart --dart-define=FIREBASE_EMULATOR_HOST=127.0.0.1
```

---

## 👥 Interactive Demonstration Scenarios

### Scenario A: Account Creation & Local Email Verification

1. On **Device A**, tap **Sign Up**:
   - Name: `Alice Walker`
   - Email: `alice@example.com`
   - Password: `Password123!`
2. On **Device B**, tap **Sign Up**:
   - Name: `Bob Vance`
   - Email: `bob@example.com`
   - Password: `Password123!`
3. Verify Email in the Emulator:
   - **Method 1 (UI)**: Navigate to `http://127.0.0.1:4000/auth` in your browser, locate the account, and mark it verified.
   - **Method 2 (Console link)**: Open the verification URL printed in the Firebase Auth Emulator terminal (`http://127.0.0.1:9099/emulator/action?mode=verifyEmail&...`).
4. Tap **I have verified my email** / verify status to proceed to `/home`.

### Scenario B: 1-on-1 Text Messaging

1. On **Device A**, tap the search icon and search for `bob@example.com`.
2. Select Bob from the search results to open the conversation.
3. Send a message: `"Hello Bob, welcome to ChatUp demo!"`.
4. Observe on **Device B**:
   - The message appears in real time.
   - Read receipt indicators update when Bob views the chat.
   - Reply: `"Hi Alice! Real-time local sync works!"`.

### Scenario C: Multi-Device Real-Time Presence

1. Observe the green online indicator next to Alice's profile on Bob's screen.
2. Background or close Device A:
   - Within seconds, Alice's status transitions to offline with an accurate `lastSeen` timestamp in Realtime Database and Firestore.
3. Bring Device A back to foreground:
   - Status instantly updates back to online.

### Scenario D: Group Messaging

1. On **Device A**, tap **New Group**:
   - Group Name: `Portfolio Review Team`
   - Add participant: `Bob Vance`
2. Send messages to the group.
3. Confirm that both Alice and Bob receive all group messages instantly with participant names and timestamps.

---

## 🛑 Stopping the Emulators Safely

When your demonstration is complete:
1. In the terminal running the Firebase emulators, press `Ctrl + C`.
2. Confirm termination if prompted so the emulators shut down cleanly.

---

## 🔒 Security & Isolation Guarantees

1. **Hard Fail-Closed Guards in Code**:
   - `Bootstrap.validateConfiguration()` in `lib/core/bootstrap/bootstrap.dart` enforces that `useEmulators: true` accepts only `demo-chatup` options and rejects Production (`chat-app-28ac0`) or Staging (`study-buddy-54266`) options, throwing a `StateError`.
   - `Bootstrap.resolveEmulatorHost()` validates `FIREBASE_EMULATOR_HOST` overrides and fails closed on empty, malformed, or cloud/production/staging hosts.
   - After initialization, `Bootstrap.init()` verifies `Firebase.app().options.projectId == 'demo-chatup'` when `useEmulators: true`.
2. **Native Android Flavor Isolation**:
   - `android/app/src/development/google-services.json` configures `package_name: com.example.chat_app.dev` against `demo-chatup`.
   - `android/app/src/development/AndroidManifest.xml` applies `res/xml/network_security_config.xml`, restricting cleartext HTTP strictly to `127.0.0.1`, `localhost`, and `10.0.2.2`.
   - `android/app/build.gradle.kts` enforces that `src/development/google-services.json` must exist before Gradle executes any development build tasks, preventing silent fallback to production credentials.
3. **Telemetry & Push Deactivation**:
   - `android/app/src/development/AndroidManifest.xml` deactivates Google Analytics, Crashlytics, and Performance collection.
   - `lib/main_development.dart` calls `Bootstrap.init(..., useEmulators: true)` directly without invoking Sentry, and `Bootstrap.runWithSentry()` also skips `SentryFlutter.init` whenever `useEmulators || environment == 'development'`.
   - `Bootstrap.init()` skips push notification initialization when `useEmulators: true`, preventing FCM network calls.
   - `functions/src/notifications.ts` skips real FCM dispatch in emulator runtime mode (`isEmulatorRuntime()`).
4. **Authoritative Staging & Production Preservation**:
   - Production and Staging configurations remain completely untouched.
   - `lib/firebase_options_staging.dart` (`authoritativeStorageBucket = null`) remains unconfigured and safe.

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Template for `lib/firebase_options.dart`.
/// Copy this file to `lib/firebase_options.dart` or run `flutterfire configure`.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      default:
        return web;
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'YOUR_FIREBASE_WEB_API_KEY',
    appId: '1:599007680612:web:b40d2c92f85bed59846771',
    messagingSenderId: '599007680612',
    projectId: 'alarm-cf82e',
    authDomain: 'alarm-cf82e.firebaseapp.com',
    storageBucket: 'alarm-cf82e.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'YOUR_FIREBASE_ANDROID_API_KEY',
    appId: '1:599007680612:android:13a0a49e99aa7e36846771',
    messagingSenderId: '599007680612',
    projectId: 'alarm-cf82e',
    storageBucket: 'alarm-cf82e.firebasestorage.app',
  );
}

// File generated manually from the Android google-services.json provided —
// matches the format `flutterfire configure` normally produces, so this is
// a drop-in if iOS/web credentials are added later via that CLI tool.
//
// Only Android is configured here, since that's the only platform's
// credentials available. Calling DefaultFirebaseOptions.currentPlatform
// on iOS/web/etc. throws clearly rather than silently using the wrong
// (or no) config — same behavior FlutterFire's own generated file has for
// any platform it wasn't given credentials for.

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions have not been configured for web — '
        'only Android credentials were provided. Run `flutterfire configure` '
        'to add web support.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for iOS — '
          'only Android credentials were provided. Add GoogleService-Info.plist '
          'and run `flutterfire configure` to add iOS support.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyD80gAF0P_HmqZINyIVx12qKi-VN-w9eW0',
    appId: '1:512306166368:android:249abfaa3909b9a68ca105',
    messagingSenderId: '512306166368',
    projectId: 'cropo-61a0c',
    storageBucket: 'cropo-61a0c.firebasestorage.app',
  );
}

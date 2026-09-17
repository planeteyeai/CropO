// Secondary Firebase app — cropopath project, dedicated specifically to
// CropO's live location/path tracking. Package name in this project's
// config (com.croppopath.app) doesn't match CropO's real package
// (com.cropeye.app) — fine specifically because this is a secondary,
// explicitly-named Firebase app rather than the default one; secondary
// apps configure purely through FirebaseOptions in Dart, not through
// google-services.json/the Gradle plugin.
//
// databaseURL matters here — this instance lives in asia-southeast1,
// not the default us-central1 region, so the region-specific URL has to
// be passed explicitly.

import 'package:firebase_core/firebase_core.dart';

class DigitalTwinFirebaseOptions {
  static const String appName = 'digitaltwin';

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDul7GWebZIO3w9txrpZnvW7FMoQHfjKx4',
    appId: '1:716773483836:android:005b7cbd3b60ebec052a39',
    messagingSenderId: '716773483836',
    projectId: 'cropopath',
    storageBucket: 'cropopath.firebasestorage.app',
    databaseURL: 'https://cropopath-default-rtdb.asia-southeast1.firebasedatabase.app',
  );
}


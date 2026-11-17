import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'dart:developer' as dev;

class MixpanelService {
  static final MixpanelService _instance = MixpanelService._internal();
  late Mixpanel _mixpanel;
  bool _initialized = false;

  factory MixpanelService() {
    return _instance;
  }

  MixpanelService._internal();

  /// Initialize Mixpanel with your project token
  /// Call this once in main() after WidgetsFlutterBinding.ensureInitialized()
  Future<void> initialize(String projectToken) async {
    if (_initialized) {
      print('✅ MIXPANEL: Already initialized');
      return;
    }

    try {
      print('🚀 MIXPANEL: Starting initialization with token: ${projectToken.substring(0, 10)}...');
      _mixpanel = await Mixpanel.init(
        projectToken,
        trackAutomaticEvents: true, // Track app opens, updates, etc.
      );
      _initialized = true;
      print('✅ MIXPANEL: Initialized successfully!');
      dev.log('Mixpanel initialized successfully');
    } catch (e) {
      print('❌ MIXPANEL INIT ERROR: $e');
      dev.log('Mixpanel initialization failed: $e');
    }
  }

  /// Identify a user and set their properties
  /// Call this after user logs in / registers
  Future<void> identifyUser({
    required String userId,
    required String email,
    required String phoneNumber,
    required String userName,
    Map<String, dynamic>? additionalProperties,
  }) async {
    if (!_initialized) return;

    try {
      // Set distinct ID (user identifier in Mixpanel)
      _mixpanel.identify(userId);

      // Set user properties (these become "super properties" - included in every event)
      Map<String, dynamic> userProperties = {
        'Email': email,
        'Phone': phoneNumber,
        'Username': userName,
        'User ID': userId,
        'Identified At': DateTime.now().toIso8601String(),
      };

      // Merge additional properties if provided
      if (additionalProperties != null) {
        userProperties.addAll(additionalProperties);
      }

      // Send to Mixpanel as super properties (included in every event)
      await _mixpanel.registerSuperProperties(userProperties);

      // Also set as People properties (for user profile)
      _mixpanel.getPeople().set('\$email', email);
      _mixpanel.getPeople().set('\$phone', phoneNumber);
      _mixpanel.getPeople().set('\$name', userName);
      
      // Set custom location properties if provided
      if (additionalProperties != null) {
        if (additionalProperties.containsKey('Village')) {
          _mixpanel.getPeople().set('\$city', additionalProperties['Village']);
        }
        if (additionalProperties.containsKey('State')) {
          _mixpanel.getPeople().set('\$region', additionalProperties['State']);
        }
        if (additionalProperties.containsKey('District')) {
          _mixpanel.getPeople().set('District', additionalProperties['District']);
        }
      }

      print('✅ MIXPANEL: User identified - $userName');
      dev.log('User identified in Mixpanel: $userId');
    } catch (e) {
      print('❌ MIXPANEL IDENTIFY ERROR: $e');
      dev.log('Mixpanel identify failed: $e');
    }
  }

  /// Track a user action/event with properties
  Future<void> trackEvent({
    required String eventName,
    Map<String, dynamic>? properties,
  }) async {
    if (!_initialized) {
      print('⚠️ MIXPANEL: Cannot track "$eventName" - not initialized');
      return;
    }

    try {
      Map<String, dynamic> eventProps = properties ?? {};
      eventProps['Timestamp'] = DateTime.now().toIso8601String();

      print('📊 MIXPANEL EVENT: "$eventName"');
      if (eventProps.length > 1) { // >1 because Timestamp is always there
        print('   Properties: ${eventProps.keys.where((k) => k != "Timestamp").join(", ")}');
      }

      await _mixpanel.track(eventName, properties: eventProps);

      dev.log('Event tracked: $eventName with props: ${eventProps.length} properties');
    } catch (e) {
      print('❌ MIXPANEL TRACK ERROR for "$eventName": $e');
      dev.log('Mixpanel track failed: $e');
    }
  }

  /// Track form submission
  Future<void> trackFormSubmit({
    required String formName,
    Map<String, dynamic>? formData,
    String? status,
  }) async {
    await trackEvent(
      eventName: 'Form Submitted',
      properties: {
        'Form Name': formName,
        'Status': status ?? 'Completed',
        'Form Data Keys': formData?.keys.toList() ?? [],
        ...?formData,
      },
    );
  }

  /// Track user registration
  Future<void> trackRegistration({
    required String userId,
    required String email,
    required String registrationType,
  }) async {
    await trackEvent(
      eventName: 'User Registered',
      properties: {
        'User ID': userId,
        'Email': email,
        'Registration Type': registrationType,
        'Registered At': DateTime.now().toIso8601String(),
      },
    );
  }

  /// Track user login
  Future<void> trackLogin({
    required String userId,
    String? loginMethod,
  }) async {
    await trackEvent(
      eventName: 'User Login',
      properties: {
        'User ID': userId,
        'Login Method': loginMethod ?? 'Standard',
        'Logged In At': DateTime.now().toIso8601String(),
      },
    );
  }

  /// Track plot creation
  Future<void> trackPlotCreated({
    required String plotId,
    required String plotName,
    required String cropType,
    double? area,
  }) async {
    await trackEvent(
      eventName: 'Plot Created',
      properties: {
        'Plot ID': plotId,
        'Plot Name': plotName,
        'Crop Type': cropType,
        'Area': area,
      },
    );
  }

  /// Track farm activity
  Future<void> trackFarmActivity({
    required String activityType,
    required String plotId,
    Map<String, dynamic>? activityDetails,
  }) async {
    await trackEvent(
      eventName: 'Farm Activity',
      properties: {
        'Activity Type': activityType,
        'Plot ID': plotId,
        ...?activityDetails,
      },
    );
  }

  /// Update user properties (for recurring properties)
  Future<void> updateUserProperties(Map<String, dynamic> properties) async {
    if (!_initialized) return;

    try {
      // Register as super properties (included in every event)
      await _mixpanel.registerSuperProperties(properties);
      
      // Also set as People properties (for user profile)
      for (var entry in properties.entries) {
        _mixpanel.getPeople().set(entry.key, entry.value);
      }
      
      // If location data is provided, set Mixpanel's special location properties
      if (properties.containsKey('Village')) {
        // Set $city to Village (this shows in City column)
        _mixpanel.getPeople().set('\$city', properties['Village']);
        // Also register as super property so it appears in events
        _mixpanel.registerSuperProperties({'\$city': properties['Village']});
      }
      if (properties.containsKey('State')) {
        // Set $region to State (this shows in Region column)
        _mixpanel.getPeople().set('\$region', properties['State']);
        _mixpanel.registerSuperProperties({'\$region': properties['State']});
      }
      if (properties.containsKey('District')) {
        _mixpanel.getPeople().set('District', properties['District']);
      }
      
      print('✅ MIXPANEL: User properties updated (${properties.length} properties)');
      dev.log('User properties updated');
    } catch (e) {
      print('❌ MIXPANEL UPDATE PROPERTIES ERROR: $e');
      dev.log('Mixpanel update properties failed: $e');
    }
  }

  /// Clear user data (on logout)
  Future<void> clearUser() async {
    if (!_initialized) return;

    try {
      await _mixpanel.reset();
      dev.log('Mixpanel user data cleared');
    } catch (e) {
      dev.log('Mixpanel reset failed: $e');
    }
  }

  /// Flush events to Mixpanel server
  Future<void> flush() async {
    if (!_initialized) return;

    try {
      await _mixpanel.flush();
      dev.log('Mixpanel events flushed');
    } catch (e) {
      dev.log('Mixpanel flush failed: $e');
    }
  }
}

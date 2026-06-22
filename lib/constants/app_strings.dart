// ═══════════════════════════════════════════════════════════════════════════
//  APP STRINGS — full UI translation table
//  Supported: English (en), Hindi (hi), Marathi (mr), Kannada (kn)
//
//  Usage:
//    final t = AppStrings.of(context);   // reads current locale from context
//    Text(t.myLands)
// ═══════════════════════════════════════════════════════════════════════════

import 'package:flutter/material.dart';

class AppStrings {
  final String languageCode;
  const AppStrings(this.languageCode);

  // Factory that reads the current app locale from context
  static AppStrings of(BuildContext context) {
    final code = Localizations.localeOf(context).languageCode;
    return AppStrings(code);
  }

  String _t(String en, String hi, String mr, String kn) {
    switch (languageCode) {
      case 'hi': return hi;
      case 'mr': return mr;
      case 'kn': return kn;
      default:   return en;
    }
  }

  // ── Navigation / General ──────────────────────────────────────────────
  String get activeField     => _t('ACTIVE FIELD',     'सक्रिय खेत',       'सक्रिय शेत',      'ಸಕ್ರಿಯ ಜಮೀನು');
  String get myField         => _t('MY FIELD',         'मेरा खेत',          'माझे शेत',        'ನನ್ನ ಹೊಲ');
  String get myLands         => _t('My Lands',         'मेरी भूमि',         'माझ्या जमिनी',    'ನನ್ನ ಜಮೀನುಗಳು');
  String get addPlot         => _t('Add Plot',         'प्लॉट जोड़ें',      'प्लॉट जोडा',      'ಪ್ಲಾಟ್ ಸೇರಿಸಿ');
  String get newPlot         => _t('New Plot',         'नया प्लॉट',         'नवीन प्लॉट',      'ಹೊಸ ಪ್ಲಾಟ್');
  String get settings        => _t('SETTINGS',         'सेटिंग्स',          'सेटिंग्ज',        'ಸೆಟ್ಟಿಂಗ್‌ಗಳು');
  String get language        => _t('Language',         'भाषा',              'भाषा',             'ಭಾಷೆ');
  String get signOut         => _t('Sign Out',         'साइन आउट',          'साइन आउट',        'ಸೈನ್ ಔಟ್');
  String get back            => _t('Back',             'वापस',              'मागे',             'ಹಿಂದೆ');
  String get loading         => _t('Loading...',       'लोड हो रहा है...',  'लोड होत आहे...', 'ಲೋಡ್ ಆಗುತ್ತಿದೆ...');
  String get locating        => _t('Locating...',      'स्थान खोजा जा रहा है...', 'स्थान शोधत आहे...', 'ಸ್ಥಳ ಹುಡುಕಲಾಗುತ್ತಿದೆ...');

  // ── Plot / Farm ───────────────────────────────────────────────────────
  String get plotName        => _t('Plot Name',        'प्लॉट का नाम',     'प्लॉटचे नाव',     'ಪ್ಲಾಟ್ ಹೆಸರು');
  String get cropType        => _t('Crop Type',        'फसल का प्रकार',    'पिकाचा प्रकार',   'ಬೆಳೆ ವಿಧ');
  String get cropVariety     => _t('Crop Variety',     'फसल की किस्म',     'पिकाची जात',      'ಬೆಳೆ ತಳಿ');
  String get plantationDate  => _t('Plantation Date',  'रोपण तिथि',        'लागवडीची तारीख',  'ನಾಟಿ ದಿನಾಂಕ');
  String get irrigation      => _t('Irrigation',       'सिंचाई',            'सिंचन',            'ನೀರಾವರಿ');
  String get drawPlotOnMap   => _t('Draw Plot on Map', 'नक्शे पर प्लॉट बनाएं', 'नकाशावर प्लॉट काढा', 'ನಕ್ಷೆಯಲ್ಲಿ ಪ್ಲಾಟ್ ಚಿತ್ರಿಸಿ');
  String get confirmPlot     => _t('Confirm Plot',     'प्लॉट की पुष्टि करें', 'प्लॉट नक्की करा', 'ಪ್ಲಾಟ್ ದೃಢಪಡಿಸಿ');
  String get register        => _t('Register',         'पंजीकरण करें',     'नोंदणी करा',       'ನೋಂದಣಿ ಮಾಡಿ');
  String get login           => _t('Login',            'लॉगिन',             'लॉगिन',            'ಲಾಗಿನ್');

  // ── Dashboard labels ─────────────────────────────────────────────────
  String get soil            => _t('SOIL',    'मिट्टी',   'माती',   'ಮಣ್ಣು');
  String get water           => _t('WATER',   'पानी',     'पाणी',   'ನೀರು');
  String get pests           => _t('PESTS',   'कीट',      'कीड',    'ಕೀಟಗಳು');
  String get growth          => _t('GROWTH',  'विकास',    'वाढ',    'ಬೆಳವಣಿಗೆ');
  String get farmStatus      => _t('FARM STATUS', 'खेत की स्थिति', 'शेताची स्थिती', 'ಫಾರ್ಮ್ ಸ್ಥಿತಿ');
  String get insights        => _t('INSIGHTS', 'अंतर्दृष्टि', 'अंतर्दृष्टी', 'ಒಳನೋಟ');
  String get aiHelp          => _t('AI HELP',  'AI सहायता', 'AI मदत', 'AI ಸಹಾಯ');
  String get farmBoard       => _t('FARM BOARD', 'फार्म बोर्ड', 'फार्म बोर्ड', 'ಫಾರ್ಮ್ ಬೋರ್ಡ್');
  String get aiScan          => _t('AI SCAN',   'AI स्कैन',  'AI स्कॅन', 'AI ಸ್ಕ್ಯಾನ್');
  String get assist          => _t('ASSIST',    'सहायक',    'सहाय्यक',  'ಸಹಾಯಕ');
  String get aiCam           => _t('AI CAM',    'AI कैमरा', 'AI कॅमेरा', 'AI ಕ್ಯಾಮ');

  // ── Weather ───────────────────────────────────────────────────────────
  String get feelsLike       => _t('Feels Like',  'महसूस होता है', 'वाटते',      'ಅನಿಸಿಕೆ');
  String get humidity        => _t('Humidity',    'नमी',           'आर्द्रता',   'ಆರ್ದ್ರತೆ');
  String get wind            => _t('Wind',        'हवा',           'वारा',       'ಗಾಳಿ');
  String get direction       => _t('Direction',   'दिशा',          'दिशा',       'ದಿಕ್ಕು');
  String get cloudCover      => _t('Cloud Cover', 'बादल आवरण',    'ढगाळपणा',   'ಮೋಡ ಮುಸುಕು');
  String get rain1h          => _t('Rain 1h',     'बारिश 1घं',    'पाऊस 1तास', 'ಮಳೆ 1ಗಂ');
  String get time            => _t('Time',        'समय',           'वेळ',        'ಸಮಯ');
  String get daytime         => _t('Daytime',     'दिन का समय',   'दिवसा',      'ಹಗಲು');
  String get night           => _t('Night',       'रात',           'रात्री',     'ರಾತ್ರಿ');
  String get checkField      => _t('Check field', 'खेत जांचें',   'शेत तपासा',  'ಹೊಲ ಪರೀಕ್ಷಿಸಿ');
  String get notNeeded       => _t('Not needed',  'आवश्यक नहीं',  'आवश्यक नाही', 'ಅಗತ್ಯವಿಲ್ಲ');
  String get irrigationLabel => _t('Irrigation',  'सिंचाई',        'सिंचन',      'ನೀರಾವರಿ');

  // ── Search / Map ─────────────────────────────────────────────────────
  String get searchHint      => _t('Search village, city, district...', 'गांव, शहर, जिला खोजें...', 'गाव, शहर, जिल्हा शोधा...', 'ಗ್ರಾಮ, ನಗರ, ಜಿಲ್ಲೆ ಹುಡುಕಿ...');
  String get useMyLocation   => _t('Use My Current Location', 'मेरी वर्तमान स्थिति उपयोग करें', 'माझे सध्याचे स्थान वापरा', 'ನನ್ನ ಪ್ರಸ್ತುತ ಸ್ಥಳ ಬಳಸಿ');
  String get navigateToGps   => _t('Navigate map to your GPS position', 'GPS स्थिति पर नेविगेट करें', 'GPS स्थानावर जा', 'GPS ಸ್ಥಾನಕ್ಕೆ ಹೋಗಿ');
  String get drawYourPlot    => _t('Draw Your Plot', 'अपना प्लॉट बनाएं', 'तुमचा प्लॉट काढा', 'ನಿಮ್ಮ ಪ್ಲಾಟ್ ಚಿತ್ರಿಸಿ');

  // ── Profile ───────────────────────────────────────────────────────────
  String get plots           => _t('Plots',  'प्लॉट',  'प्लॉट',  'ಪ್ಲಾಟ್‌ಗಳು');
  String get status          => _t('Status', 'स्थिति', 'स्थिती', 'ಸ್ಥಿತಿ');
  String get active          => _t('Active', 'सक्रिय', 'सक्रिय', 'ಸಕ್ರಿಯ');
  String get app             => _t('App',    'ऐप',     'अ‍ॅप',    'ಆ್ಯಪ್');

  // ── Registration ─────────────────────────────────────────────────────
  String get firstName       => _t('First Name',     'पहला नाम',       'पहिले नाव',      'ಮೊದಲ ಹೆಸರು');
  String get lastName        => _t('Last Name',      'अंतिम नाम',      'आडनाव',           'ಕೊನೆಯ ಹೆಸರು');
  String get username        => _t('Username',       'उपयोगकर्ता नाम', 'वापरकर्ता नाव',  'ಬಳಕೆದಾರ ಹೆಸರು');
  String get email           => _t('Email',          'ईमेल',            'ईमेल',            'ಇಮೇಲ್');
  String get password        => _t('Password',       'पासवर्ड',         'पासवर्ड',         'ಪಾಸ್‌ವರ್ಡ್');
  String get phoneNumber     => _t('Phone Number',   'फोन नंबर',        'फोन नंबर',        'ಫೋನ್ ನಂಬರ್');
  String get village         => _t('Village',        'गांव',            'गाव',             'ಗ್ರಾಮ');
  String get taluka          => _t('Taluka',         'तालुका',          'तालुका',          'ತಾಲೂಕ');
  String get district        => _t('District',       'जिला',            'जिल्हा',          'ಜಿಲ್ಲೆ');
  String get state           => _t('State',          'राज्य',           'राज्य',           'ರಾಜ್ಯ');

  // ── Registration ─────────────────────────────────────────────────────
  String get registerYourFace    => _t('Register Your Face',    'अपना चेहरा दर्ज करें',   'तुमचा चेहरा नोंदवा',     'ನಿಮ್ಮ ಮುಖ ನೋಂದಣಿ ಮಾಡಿ');
  String get oneTapLogin         => _t('For one-tap login in the future', 'भविष्य में एक-टैप लॉगिन के लिए', 'भविष्यात एक-टॅप लॉगिनसाठी', 'ಭವಿಷ್ಯದಲ್ಲಿ ಒಂದು-ಟ್ಯಾಪ್ ಲಾಗಿನ್‌ಗಾಗಿ');
  String get skip                => _t('Skip →',                'छोड़ें →',                 'वगळा →',                  'ಬಿಟ್ಟುಬಿಡಿ →');
  String get optionalFaceLater   => _t('OPTIONAL — You can register later from Profile Settings', 'वैकल्पिक — बाद में प्रोफाइल सेटिंग्स से दर्ज करें', 'ऐच्छिक — नंतर प्रोफाइल सेटिंग्जमधून नोंदवा', 'ಐಚ್ಛಿಕ — ನಂತರ ಪ್ರೊಫೈಲ್ ಸೆಟ್ಟಿಂಗ್‌ಗಳಿಂದ ನೋಂದಣಿ ಮಾಡಿ');
  String get registration        => _t('Registration',          'पंजीकरण',                 'नोंदणी',                  'ನೋಂದಣಿ');
  String get createFarmerAccount => _t('CREATE YOUR FARMER ACCOUNT', 'अपना किसान खाता बनाएं', 'तुमचे शेतकरी खाते तयार करा', 'ನಿಮ್ಮ ರೈತ ಖಾತೆ ರಚಿಸಿ');
  String get cropDetails         => _t('Crop Details',          'फसल विवरण',               'पिकाचे तपशील',           'ಬೆಳೆ ವಿವರಗಳು');
  String get primaryFieldInfo    => _t('PRIMARY FIELD INFORMATION', 'प्राथमिक खेत जानकारी', 'प्राथमिक शेत माहिती',   'ಪ್ರಾಥಮಿಕ ಹೊಲ ಮಾಹಿತಿ');

  // ── Add Plot ──────────────────────────────────────────────────────────
  String get addCropDetails      => _t('ADD CROP DETAILS',      'फसल विवरण जोड़ें',        'पिकाचे तपशील जोडा',      'ಬೆಳೆ ವಿವರಗಳನ್ನು ಸೇರಿಸಿ');
  String get cropSpacing         => _t('CROP SPACING',          'फसल दूरी',                'पिकाचे अंतर',             'ಬೆಳೆ ಅಂತರ');
  String get suggestedForCrop    => _t('Suggested for crop:',   'फसल के लिए सुझाव:',       'पिकासाठी सुचवलेले:',     'ಬೆಳೆಗಾಗಿ ಸೂಚಿಸಲಾಗಿದೆ:');
  String get preview             => _t('Preview',               'पूर्वावलोकन',             'पूर्वावलोकन',             'ಮುನ್ನೋಟ');
  String get cm                  => _t('cm',                    'सेमी',                    'सेमी',                    'ಸೆಂ.ಮೀ');

  // ── Measure ───────────────────────────────────────────────────────────
  String get save                => _t('Save',                  'सहेजें',                  'जतन करा',                 'ಉಳಿಸಿ');
  String get savedMeasurements   => _t('Saved Measurements',    'सहेजे गए माप',            'जतन केलेले मोजमाप',      'ಉಳಿಸಿದ ಅಳತೆಗಳು');
  String get distance            => _t('Distance',              'दूरी',                    'अंतर',                    'ದೂರ');
  String get area                => _t('Area',                  'क्षेत्रफल',               'क्षेत्रफळ',               'ವಿಸ್ತೀರ್ಣ');
  String get tractorPath         => _t('Tractor Path',          'ट्रैक्टर मार्ग',          'ट्रॅक्टर मार्ग',          'ಟ್ರ್ಯಾಕ್ಟರ್ ಮಾರ್ಗ');
  String get spacing             => _t('Spacing',               'दूरी/अंतर',               'अंतर',                    'ಅಂತರ');
  String get tapPoints           => _t('Tap at least 2 points', 'कम से कम 2 बिंदु टैप करें', 'किमान 2 बिंदू टॅप करा', 'ಕನಿಷ್ಠ 2 ಬಿಂದುಗಳನ್ನು ಟ್ಯಾಪ್ ಮಾಡಿ');
  String get tapTwoPlants        => _t('Tap 2 plants',          '2 पौधे टैप करें',         '2 झाडे टॅप करा',         '2 ಗಿಡಗಳನ್ನು ಟ್ಯಾಪ್ ಮಾಡಿ');

  // ── Insights ──────────────────────────────────────────────────────────
  String get farmInsights        => _t('Farm Insights',         'खेत अंतर्दृष्टि',         'शेत अंतर्दृष्टी',        'ಫಾರ್ಮ್ ಒಳನೋಟ');
  String get aiPoweredIntel      => _t('AI-powered field intelligence · Live data', 'AI-संचालित खेत बुद्धिमत्ता · लाइव डेटा', 'AI-चालित शेत बुद्धिमत्ता · थेट डेटा', 'AI-ಚಾಲಿತ ಹೊಲ ಬುದ್ಧಿಮತ್ತೆ · ನೇರ ಡೇಟಾ');
  String get findNearbyStorage   => _t('Find Nearby Storage',   'नजदीकी भंडारण खोजें',    'जवळचे साठवण शोधा',       'ಹತ್ತಿರದ ಶೇಖರಣೆ ಹುಡುಕಿ');
  String get soilMoistureLevels  => _t('Soil Moisture Levels',  'मिट्टी नमी स्तर',         'माती ओलावा पातळी',       'ಮಣ್ಣಿನ ತೇವಾಂಶ ಮಟ್ಟ');
  String get applyRecommendation => _t('Apply Recommendation',  'सिफारिश लागू करें',       'शिफारस लागू करा',        'ಶಿಫಾರಸ್ ಅನ್ವಯಿಸಿ');
  String get noPestAlerts        => _t('No pest alerts for this field', 'इस खेत के लिए कोई कीट अलर्ट नहीं', 'या शेतासाठी कीड अलर्ट नाही', 'ಈ ಹೊಲಕ್ಕೆ ಕೀಟ ಎಚ್ಚರಿಕೆ ಇಲ್ಲ');
  String get gotIt               => _t('Got it',                'समझ गया',                 'समजले',                   'ಅರ್ಥವಾಯಿತು');
  String get retry               => _t('Retry',                 'पुनः प्रयास करें',        'पुन्हा प्रयत्न करा',     'ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ');
  String get search              => _t('Search',                'खोजें',                   'शोधा',                    'ಹುಡುಕಿ');
  String get live                => _t('LIVE',                  'लाइव',                    'थेट',                     'ನೇರ');

  // ── Side Panels ───────────────────────────────────────────────────────
  String get overallSoilHealth   => _t('OVERALL SOIL HEALTH',   'समग्र मिट्टी स्वास्थ्य',  'एकूण माती आरोग्य',       'ಒಟ್ಟಾರೆ ಮಣ್ಣಿನ ಆರೋಗ್ಯ');
  String get soilHealthTrends    => _t('Soil Health Trends',    'मिट्टी स्वास्थ्य रुझान',  'माती आरोग्य ट्रेंड',     'ಮಣ್ಣಿನ ಆರೋಗ್ಯ ಪ್ರವೃತ್ತಿ');
  String get last7Days           => _t('Last 7 Days',           'पिछले 7 दिन',              'मागील 7 दिवस',           'ಕಳೆದ 7 ದಿನಗಳು');
  String get aiActionPlan        => _t('AI ACTION PLAN',        'AI कार्य योजना',           'AI कृती योजना',           'AI ಕ್ರಿಯಾ ಯೋಜನೆ');
  String get microClimate        => _t('MICRO-CLIMATE',         'माइक्रो-क्लाइमेट',        'मायक्रो-क्लायमेट',       'ಮೈಕ್ರೋ-ಕ್ಲೈಮೇಟ್');
  String get myLandsTitle        => _t('My Lands',              'मेरी जमीनें',              'माझ्या जमिनी',           'ನನ್ನ ಜಮೀನುಗಳು');
  String get registerNewPlot     => _t('Register New Plot',     'नया प्लॉट दर्ज करें',     'नवीन प्लॉट नोंदवा',      'ಹೊಸ ಪ್ಲಾಟ್ ನೋಂದಣಿ ಮಾಡಿ');
  String get deletePlot          => _t('Delete Plot',           'प्लॉट हटाएं',             'प्लॉट हटवा',              'ಪ್ಲಾಟ್ ಅಳಿಸಿ');
  String get cancel              => _t('Cancel',                'रद्द करें',               'रद्द करा',                'ರದ್ದುಮಾಡಿ');
  String get delete              => _t('Delete',                'हटाएं',                   'हटवा',                    'ಅಳಿಸಿ');
  String get markResolved        => _t('Mark Issue as Resolved','समस्या हल के रूप में चिह्नित करें', 'समस्या निराकरण म्हणून चिन्हांकित करा', 'ಸಮಸ್ಯೆಯನ್ನು ಪರಿಹರಿಸಿದಂತೆ ಗುರುತಿಸಿ');
  String get marketTrends        => _t('Market Trends',         'बाजार रुझान',             'बाजार ट्रेंड',            'ಮಾರುಕಟ್ಟೆ ಪ್ರವೃತ್ತಿ');
  String get smartScanner        => _t('SMART SCANNER',         'स्मार्ट स्कैनर',          'स्मार्ट स्कॅनर',          'ಸ್ಮಾರ್ಟ್ ಸ್ಕ್ಯಾನರ್');
  String get takePhoto           => _t('Take Photo',            'फ़ोटो लें',               'फोटो काढा',               'ಫೋಟೋ ತೆಗೆಯಿರಿ');
  String get uploadFromGallery   => _t('Upload from Gallery',   'गैलरी से अपलोड करें',    'गॅलरीमधून अपलोड करा',   'ಗ್ಯಾಲರಿಯಿಂದ ಅಪ್‌ಲೋಡ್ ಮಾಡಿ');
  String get analyzing           => _t('Analyzing...',          'विश्लेषण हो रहा है...',   'विश्लेषण होत आहे...',   'ವಿಶ್ಲೇಷಿಸಲಾಗುತ್ತಿದೆ...');
  String get scanAnother         => _t('Scan Another',          'दूसरा स्कैन करें',        'आणखी स्कॅन करा',         'ಇನ್ನೊಂದು ಸ್ಕ್ಯಾನ್ ಮಾಡಿ');
  String get activeStrategy      => _t('ACTIVE STRATEGY',       'सक्रिय रणनीति',           'सक्रिय धोरण',             'ಸಕ್ರಿಯ ತಂತ್ರ');

  // ── Market & Storage ─────────────────────────────────────────────────
  String get marketStorage       => _t('Market & Storage',      'बाजार और भंडारण',         'बाजार आणि साठवण',        'ಮಾರುಕಟ್ಟೆ ಮತ್ತು ಶೇಖರಣೆ');
  String get trustedWarehouses   => _t('Our Trusted Warehouses', 'हमारे विश्वसनीय गोदाम',  'आमची विश्वासू गोदामे',   'ನಮ್ಮ ವಿಶ್ವಾಸಾರ್ಹ ಗೋದಾಮುಗಳು');
  String get requested           => _t('Requested',             'अनुरोध किया',             'विनंती केलेले',           'ವಿನಂತಿಸಲಾಗಿದೆ');
  String get noWarehousesFound   => _t('No registered warehouses found', 'कोई पंजीकृत गोदाम नहीं मिला', 'कोणतेही नोंदणीकृत गोदाम सापडले नाही', 'ನೋಂದಾಯಿತ ಗೋದಾಮುಗಳು ಕಂಡುಬಂದಿಲ್ಲ');
  String get searchRadius        => _t('Search Radius',         'खोज त्रिज्या',            'शोध त्रिज्या',            'ಹುಡುಕಾಟ ತ್ರಿಜ್ಯ');
  String get navigate            => _t('Navigate',              'नेविगेट करें',            'नेव्हिगेट करा',           'ನ್ಯಾವಿಗೇಟ್ ಮಾಡಿ');
  String get copyAddress         => _t('Copy Address',          'पता कॉपी करें',           'पत्ता कॉपी करा',         'ವಿಳಾಸ ನಕಲಿಸಿ');
  String get addressCopied       => _t('Address copied',        'पता कॉपी किया गया',       'पत्ता कॉपी केला',        'ವಿಳಾಸ ನಕಲಿಸಲಾಗಿದೆ');

  // ── Warehouse Manager ─────────────────────────────────────────────────
  String get warehouseManager    => _t('Warehouse Manager',     'गोदाम प्रबंधक',           'गोदाम व्यवस्थापक',       'ಗೋದಾಮು ನಿರ್ವಾಹಕ');
  String get registerWarehouse   => _t('Register Warehouse',    'गोदाम दर्ज करें',         'गोदाम नोंदवा',            'ಗೋದಾಮು ನೋಂದಣಿ ಮಾಡಿ');
  String get loginToDashboard    => _t('Login to Dashboard',    'डैशबोर्ड में लॉगिन करें', 'डॅशबोर्डवर लॉगिन करा',  'ಡ್ಯಾಶ್‌ಬೋರ್ಡ್‌ಗೆ ಲಾಗಿನ್ ಮಾಡಿ');
  String get farmerDirectory     => _t('Farmer Directory',      'किसान निर्देशिका',         'शेतकरी निर्देशिका',      'ರೈತ ಡೈರೆಕ್ಟರಿ');
  String get addRacks            => _t('Add Racks',             'रैक जोड़ें',              'रॅक जोडा',                'ರ್ಯಾಕ್‌ಗಳನ್ನು ಸೇರಿಸಿ');
  String get warehouseRacks      => _t('Warehouse Racks',       'गोदाम रैक',               'गोदाम रॅक',               'ಗೋದಾಮು ರ್ಯಾಕ್‌ಗಳು');
  String get noRacksYet          => _t('No racks yet',          'अभी कोई रैक नहीं',        'अद्याप रॅक नाहीत',       'ಇನ್ನೂ ರ್ಯಾಕ್‌ಗಳಿಲ್ಲ');
  String get noBookingRequests   => _t('No booking requests',   'कोई बुकिंग अनुरोध नहीं',  'कोणतेही बुकिंग विनंती नाहीत', 'ಯಾವುದೇ ಬುಕಿಂಗ್ ವಿನಂತಿಗಳಿಲ್ಲ');
  String get couldNotLoadFarmers => _t('Could not load farmers', 'किसान लोड नहीं हो सके',  'शेतकरी लोड होऊ शकले नाहीत', 'ರೈತರನ್ನು ಲೋಡ್ ಮಾಡಲು ಸಾಧ್ಯವಾಗಲಿಲ್ಲ');
  String get noFarmersFound      => _t('No farmers found',      'कोई किसान नहीं मिला',     'कोणताही शेतकरी आढळला नाही', 'ಯಾವುದೇ ರೈತರು ಕಂಡುಬಂದಿಲ್ಲ');
  String get pullToRefresh       => _t('Pull down to refresh',  'रिफ्रेश करने के लिए खींचें', 'रिफ्रेश करण्यासाठी खाली खेचा', 'ರಿಫ್ರೆಶ್ ಮಾಡಲು ಕೆಳಗೆ ಎಳೆಯಿರಿ');
  String get updateRackStatus    => _t('Update Rack Status',    'रैक स्थिति अपडेट करें',   'रॅक स्थिती अपडेट करा',  'ರ್ಯಾಕ್ ಸ್ಥಿತಿ ಅಪ್‌ಡೇಟ್ ಮಾಡಿ');
  String get update              => _t('Update',                'अपडेट करें',              'अपडेट करा',               'ಅಪ್‌ಡೇಟ್ ಮಾಡಿ');

  // ── Path Log ─────────────────────────────────────────────────────────
  String get pathLog             => _t('PATH LOG',              'पथ लॉग',                  'मार्ग लॉग',               'ಮಾರ್ಗ ಲಾಗ್');
  String get noPathsSaved        => _t('No paths saved yet.',   'अभी कोई पथ सहेजा नहीं।', 'अद्याप कोणताही मार्ग जतन नाही.', 'ಇನ್ನೂ ಯಾವುದೇ ಮಾರ್ಗ ಉಳಿಸಲಾಗಿಲ್ಲ.');
  String get useMeasureTool      => _t('Use Measure tool to record paths.', 'मार्ग रिकॉर्ड करने के लिए माप उपकरण उपयोग करें.', 'मार्ग नोंदवण्यासाठी मापन साधन वापरा.', 'ಮಾರ್ಗಗಳನ್ನು ದಾಖಲಿಸಲು ಅಳತೆ ಸಾಧನ ಬಳಸಿ.');

  // ── Additional UI strings ─────────────────────────────────────────────
  String get fetchingLiveSoilData  => _t('Fetching live soil data…',        'लाइव मिट्टी डेटा प्राप्त हो रहा है…', 'थेट माती डेटा मिळवत आहे…',    'ನೇರ ಮಣ್ಣಿನ ಡೇಟಾ ತರಲಾಗುತ್ತಿದೆ…');
  String get realTimeSatellite     => _t('Real-time satellite analysis',     'रियल-टाइम उपग्रह विश्लेषण',          'रिअल-टाइम उपग्रह विश्लेषण',   'ರಿಯಲ್-ಟೈಮ್ ಉಪಗ್ರಹ ವಿಶ್ಲೇಷಣೆ');
  String get perQuintal            => _t('Per Quintal',                      'प्रति क्विंटल',                       'प्रति क्विंटल',                'ಪ್ರತಿ ಕ್ವಿಂಟಲ್');
  String get confidence            => _t('Confidence',                       'विश्वास',                             'आत्मविश्वास',                  'ವಿಶ್ವಾಸ');
  String get fruitAnalysis         => _t('Fruit Analysis',                   'फल विश्लेषण',                         'फळ विश्लेषण',                  'ಹಣ್ಣಿನ ವಿಶ್ಲೇಷಣೆ');
  String get totalFruitsDetected   => _t('Total Fruits Detected',            'कुल फल पाए गए',                       'एकूण फळे आढळली',               'ಒಟ್ಟು ಹಣ್ಣುಗಳು ಪತ್ತೆ');
  String get healthScore           => _t('Health Score',                     'स्वास्थ्य स्कोर',                     'आरोग्य स्कोर',                 'ಆರೋಗ್ಯ ಸ್ಕೋರ್');
  String get reset                 => _t('Reset',                            'रीसेट',                               'रीसेट',                        'ರೀಸೆಟ್');
  String get places                => _t('Places',                           'स्थान',                               'ठिकाणे',                       'ಸ್ಥಳಗಳು');
  String get loadingWarehouses     => _t('Loading registered warehouses…',   'पंजीकृत गोदाम लोड हो रहे हैं…',     'नोंदणीकृत गोदामे लोड होत आहेत…', 'ನೋಂದಾಯಿತ ಗೋದಾಮುಗಳನ್ನು ಲೋಡ್ ಮಾಡಲಾಗುತ್ತಿದೆ…');
  String get noWarehousesRegistered => _t('No warehouses are registered in the system yet.', 'सिस्टम में अभी कोई गोदाम पंजीकृत नहीं है।', 'सिस्टममध्ये अद्याप कोणतेही गोदाम नोंदणीकृत नाही.', 'ಸಿಸ್ಟಮ್‌ನಲ್ಲಿ ಇನ್ನೂ ಯಾವುದೇ ಗೋದಾಮು ನೋಂದಣಿಯಾಗಿಲ್ಲ.');
  String get requestRackStorage    => _t('Request Rack Storage',             'रैक स्टोरेज अनुरोध करें',            'रॅक स्टोरेज विनंती करा',      'ರ್ಯಾಕ್ ಸ್ಟೋರೇಜ್ ವಿನಂತಿಸಿ');
  String get submitRequest         => _t('Submit Request',                   'अनुरोध सबमिट करें',                   'विनंती सबमिट करा',             'ವಿನಂತಿ ಸಲ್ಲಿಸಿ');
  String get ok                    => _t('OK',                               'ठीक है',                              'ठीक आहे',                      'ಸರಿ');
  String get request               => _t('Request',                          'अनुरोध',                              'विनंती',                       'ವಿನಂತಿ');
  String get storeManageCrops      => _t('Store and manage crops from nearby farmers.', 'नजदीकी किसानों की फसल संग्रहीत और प्रबंधित करें।', 'जवळच्या शेतकऱ्यांच्या पिकांची साठवण आणि व्यवस्थापन करा.', 'ಹತ್ತಿರದ ರೈತರ ಬೆಳೆಗಳನ್ನು ಸಂಗ್ರಹಿಸಿ ಮತ್ತು ನಿರ್ವಹಿಸಿ.');
  String get warehouseLogin        => _t('Warehouse Login',                  'गोदाम लॉगिन',                         'गोदाम लॉगिन',                  'ಗೋದಾಮು ಲಾಗಿನ್');
  String get loginBtn              => _t('Login',                            'लॉगिन',                               'लॉगिन',                        'ಲಾಗಿನ್');
  String get statusLabel           => _t('Status',                           'स्थिति',                              'स्थिती',                       'ಸ್ಥಿತಿ');
  String get empty                 => _t('EMPTY',                            'खाली',                                'रिकामे',                       'ಖಾಲಿ');
  String get book                  => _t('BOOK',                             'बुक करें',                            'बुक करा',                      'ಬುಕ್ ಮಾಡಿ');
  String get reject                => _t('Reject',                           'अस्वीकार करें',                       'नाकारा',                       'ತಿರಸ್ಕರಿಸಿ');
  String get accept                => _t('Accept',                           'स्वीकार करें',                        'स्वीकारा',                     'ಸ್ವೀಕರಿಸಿ');
  String get fieldStatus           => _t('Field Status',                     'खेत स्थिति',                          'शेत स्थिती',                   'ಹೊಲದ ಸ್ಥಿತಿ');
  String get mapType               => _t('Map Type',                         'मानचित्र प्रकार',                     'नकाशा प्रकार',                 'ನಕ್ಷೆ ವಿಧ');
  String get layers                => _t('Layers',                           'परतें',                               'थर',                           'ಪದರಗಳು');
  String get clearPin              => _t('Clear Pin',                        'पिन हटाएं',                           'पिन काढा',                     'ಪಿನ್ ತೆಗೆಯಿರಿ');
  String get setUp                 => _t('SET UP',                           'सेट करें',                            'सेट करा',                      'ಸೆಟ್ ಅಪ್');
  String get deleteAccount         => _t('Delete Account',                   'खाता हटाएं',                          'खाते हटवा',                    'ಖಾತೆ ಅಳಿಸಿ');
  String get enterPasswordConfirm  => _t('Enter your password to confirm:',  'पुष्टि के लिए अपना पासवर्ड दर्ज करें:', 'पुष्टी करण्यासाठी तुमचा पासवर्ड टाका:', 'ದೃಢಪಡಿಸಲು ನಿಮ್ಮ ಪಾಸ್‌ವರ್ಡ್ ನಮೂದಿಸಿ:');
  String get yesDelete             => _t('Yes, Delete',                      'हाँ, हटाएं',                          'होय, हटवा',                    'ಹೌದು, ಅಳಿಸಿ');
  String get evapotranspiration    => _t('Evapotranspiration',               'वाष्पोत्सर्जन',                        'बाष्पोत्सर्जन',                'ಆವಿಯಾಗುವಿಕೆ');
  String get fieldStats            => _t('Field Stats',                      'खेत आँकड़े',                          'शेत आकडेवारी',                'ಹೊಲದ ಅಂಕಿ-ಅಂಶ');
  String get optimal               => _t('Optimal: 60–80%',                  'इष्टतम: 60–80%',                      'इष्टतम: 60–80%',               'ಅತ್ಯುತ್ತಮ: 60–80%');

  // ── API / Technical status ────────────────────────────────────────────
  String get bookingFailed      => _t('Booking failed (server error)', 'बुकिंग विफल (सर्वर त्रुटि)', 'बुकिंग अयशस्वी (सर्व्हर त्रुटी)', 'ಬುಕಿಂಗ್ ವಿಫಲವಾಯಿತು (ಸರ್ವರ್ ದೋಷ)');
  String get aiActionPlanLabel  => _t('AI Action Plan',  'AI कार्य योजना',    'AI कृती योजना',     'AI ಕ್ರಿಯಾ ಯೋಜನೆ');
  String get apiUnreachable     => _t('API Unreachable', 'API पहुंचयोग्य नहीं', 'API पोहोचण्यायोग्य नाही', 'API ತಲುಪಲು ಸಾಧ್ಯವಿಲ್ಲ');
  String get connectingGrapeApi => _t('Connecting to Grape API…', 'Grape API से कनेक्ट हो रहा है…', 'Grape API शी कनेक्ट होत आहे…', 'Grape API ಗೆ ಸಂಪರ್ಕಿಸಲಾಗುತ್ತಿದೆ…');
  String get sendingToGrapeApi  => _t('Sending to Grape API…', 'Grape API को भेजा जा रहा है…', 'Grape API ला पाठवत आहे…', 'Grape API ಗೆ ಕಳುಹಿಸಲಾಗುತ್ತಿದೆ…');
  String get yoloRunning        => _t('YOLOv8 detection running on server', 'YOLOv8 डिटेक्शन सर्वर पर चल रहा है', 'YOLOv8 डिटेक्शन सर्व्हरवर चालू आहे', 'YOLOv8 ಪತ್ತೆ ಸರ್ವರ್‌ನಲ್ಲಿ ಚಲಿಸುತ್ತಿದೆ');
  String get annotatedProcessed => _t('Annotated video processed on server', 'एनोटेटेड वीडियो सर्वर पर प्रोसेस किया गया', 'एनोटेटेड व्हिडिओ सर्व्हरवर प्रोसेस केला', 'ಎನೋಟೇಟೆಡ್ ವೀಡಿಯೊ ಸರ್ವರ್‌ನಲ್ಲಿ ಸಂಸ್ಕರಿಸಲಾಗಿದೆ');
  String get liveApi            => _t('LIVE · API',      'लाइव · API',        'थेट · API',         'ನೇರ · API');
}

// ═══════════════════════════════════════════════════════════════════════════
//  APP STRINGS — full UI translation table
//  Supported: English (en), Hindi (hi), Marathi (mr), Kannada (kn), Tamil (ta)
//
//  Usage:
//    final t = AppStrings.of(context);   // reads current locale from context
//    Text(t.myLands)
//
//  NOTE ON TAMIL: these translations were produced for app-wide coverage and
//  are reasonable for everyday UI vocabulary, but a few domain-specific
//  agricultural/technical terms (e.g. GNDVI, specific sensor names) are
//  intentionally left transliterated or lightly adapted. Recommend a native
//  Tamil agronomy speaker review before shipping to Tamil-speaking regions.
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

  String _t(String en, String hi, String mr, String kn, String ta) {
    switch (languageCode) {
      case 'hi': return hi;
      case 'mr': return mr;
      case 'kn': return kn;
      case 'ta': return ta;
      default:   return en;
    }
  }

  // ── Navigation / General ──────────────────────────────────────────────
  String get activeField     => _t('ACTIVE FIELD',     'सक्रिय खेत',       'सक्रिय शेत',      'ಸಕ್ರಿಯ ಜಮೀನು', 'செயலில் உள்ள வயல்');
  String get myField         => _t('MY FIELD',         'मेरा खेत',          'माझे शेत',        'ನನ್ನ ಹೊಲ', 'எனது வயல்');
  String get myLands         => _t('My Lands',         'मेरी भूमि',         'माझ्या जमिनी',    'ನನ್ನ ಜಮೀನುಗಳು', 'எனது நிலங்கள்');
  String get addPlot         => _t('Add Plot',         'प्लॉट जोड़ें',      'प्लॉट जोडा',      'ಪ್ಲಾಟ್ ಸೇರಿಸಿ', 'நிலம் சேர்க்க');
  String get newPlot         => _t('New Plot',         'नया प्लॉट',         'नवीन प्लॉट',      'ಹೊಸ ಪ್ಲಾಟ್', 'புதிய நிலம்');
  String get settings        => _t('SETTINGS',         'सेटिंग्स',          'सेटिंग्ज',        'ಸೆಟ್ಟಿಂಗ್‌ಗಳು', 'அமைப்புகள்');
  String get language        => _t('Language',         'भाषा',              'भाषा',             'ಭಾಷೆ', 'மொழி');
  String get signOut         => _t('Sign Out',         'साइन आउट',          'साइन आउट',        'ಸೈನ್ ಔಟ್', 'வெளியேறு');
  String get back            => _t('Back',             'वापस',              'मागे',             'ಹಿಂದೆ', 'பின்');
  String get loading         => _t('Loading...',       'लोड हो रहा है...',  'लोड होत आहे...', 'ಲೋಡ್ ಆಗುತ್ತಿದೆ...', 'ஏற்றுகிறது...');
  String get locating        => _t('Locating...',      'स्थान खोजा जा रहा है...', 'स्थान शोधत आहे...', 'ಸ್ಥಳ ಹುಡುಕಲಾಗುತ್ತಿದೆ...', 'இருப்பிடம் கண்டறியப்படுகிறது...');

  // ── Plot / Farm ───────────────────────────────────────────────────────
  String get plotName        => _t('Plot Name',        'प्लॉट का नाम',     'प्लॉटचे नाव',     'ಪ್ಲಾಟ್ ಹೆಸರು', 'நில பெயர்');
  String get cropType        => _t('Crop Type',        'फसल का प्रकार',    'पिकाचा प्रकार',   'ಬೆಳೆ ವಿಧ', 'பயிர் வகை');
  String get cropVariety     => _t('Crop Variety',     'फसल की किस्म',     'पिकाची जात',      'ಬೆಳೆ ತಳಿ', 'பயிர் இனம்');
  String get plantationDate  => _t('Plantation Date',  'रोपण तिथि',        'लागवडीची तारीख',  'ನಾಟಿ ದಿನಾಂಕ', 'நடவு தேதி');
  String get irrigation      => _t('Irrigation',       'सिंचाई',            'सिंचन',            'ನೀರಾವರಿ', 'பாசனம்');
  String get drawPlotOnMap   => _t('Draw Plot on Map', 'नक्शे पर प्लॉट बनाएं', 'नकाशावर प्लॉट काढा', 'ನಕ್ಷೆಯಲ್ಲಿ ಪ್ಲಾಟ್ ಚಿತ್ರಿಸಿ', 'வரைபடத்தில் நிலத்தை வரையவும்');
  String get confirmPlot     => _t('Confirm Plot',     'प्लॉट की पुष्टि करें', 'प्लॉट नक्की करा', 'ಪ್ಲಾಟ್ ದೃಢಪಡಿಸಿ', 'நிலத்தை உறுதிப்படுத்தவும்');
  String get register        => _t('Register',         'पंजीकरण करें',     'नोंदणी करा',       'ನೋಂದಣಿ ಮಾಡಿ', 'பதிவு செய்யவும்');
  String get login           => _t('Login',            'लॉगिन',             'लॉगिन',            'ಲಾಗಿನ್', 'உள்நுழை');

  // ── Dashboard labels ─────────────────────────────────────────────────
  String get soil            => _t('SOIL',    'मिट्टी',   'माती',   'ಮಣ್ಣು', 'மண்');
  String get water           => _t('WATER',   'पानी',     'पाणी',   'ನೀರು', 'நீர்');
  String get pests           => _t('PESTS',   'कीट',      'कीड',    'ಕೀಟಗಳು', 'பூச்சிகள்');
  String get growth          => _t('GROWTH',  'विकास',    'वाढ',    'ಬೆಳವಣಿಗೆ', 'வளர்ச்சி');
  String get farmStatus      => _t('FARM STATUS', 'खेत की स्थिति', 'शेताची स्थिती', 'ಫಾರ್ಮ್ ಸ್ಥಿತಿ', 'பண்ணை நிலை');
  String get insights        => _t('INSIGHTS', 'अंतर्दृष्टि', 'अंतर्दृष्टी', 'ಒಳನೋಟ', 'நுண்ணறிவு');
  String get aiHelp          => _t('CROPO HELP',  'CropO सहायता', 'CropO मदत', 'CropO ಸಹಾಯ', 'CropO உதவி');
  String get farmBoard       => _t('FARM BOARD', 'फार्म बोर्ड', 'फार्म बोर्ड', 'ಫಾರ್ಮ್ ಬೋರ್ಡ್', 'பண்ணை பலகை');
  String get aiScan          => _t('CROPO SCAN',   'CropO स्कैन',  'CropO स्कॅन', 'CropO ಸ್ಕ್ಯಾನ್', 'CropO ஸ்கேன்');
  String get assist          => _t('ASSIST',    'सहायक',    'सहाय्यक',  'ಸಹಾಯಕ', 'உதவியாளர்');
  String get aiCam           => _t('CROPO CAM',    'CropO कैमरा', 'CropO कॅमेरा', 'CropO ಕ್ಯಾಮ', 'CropO கேமரா');

  // ── Weather ───────────────────────────────────────────────────────────
  String get feelsLike       => _t('Feels Like',  'महसूस होता है', 'वाटते',      'ಅನಿಸಿಕೆ', 'உணரும் வெப்பநிலை');
  String get humidity        => _t('Humidity',    'नमी',           'आर्द्रता',   'ಆರ್ದ್ರತೆ', 'ஈரப்பதம்');
  String get wind            => _t('Wind',        'हवा',           'वारा',       'ಗಾಳಿ', 'காற்று');
  String get direction       => _t('Direction',   'दिशा',          'दिशा',       'ದಿಕ್ಕು', 'திசை');
  String get cloudCover      => _t('Cloud Cover', 'बादल आवरण',    'ढगाळपणा',   'ಮೋಡ ಮುಸುಕು', 'மேக அடர்த்தி');
  String get rain1h          => _t('Rain 1h',     'बारिश 1घं',    'पाऊस 1तास', 'ಮಳೆ 1ಗಂ', 'மழை 1மணி');
  String get time            => _t('Time',        'समय',           'वेळ',        'ಸಮಯ', 'நேரம்');
  String get daytime         => _t('Daytime',     'दिन का समय',   'दिवसा',      'ಹಗಲು', 'பகல்');
  String get night           => _t('Night',       'रात',           'रात्री',     'ರಾತ್ರಿ', 'இரவு');
  String get checkField      => _t('Check field', 'खेत जांचें',   'शेत तपासा',  'ಹೊಲ ಪರೀಕ್ಷಿಸಿ', 'வயலை சரிபார்க்கவும்');
  String get notNeeded       => _t('Not needed',  'आवश्यक नहीं',  'आवश्यक नाही', 'ಅಗತ್ಯವಿಲ್ಲ', 'தேவையில்லை');
  String get irrigationLabel => _t('Irrigation',  'सिंचाई',        'सिंचन',      'ನೀರಾವರಿ', 'பாசனம்');

  // ── Search / Map ─────────────────────────────────────────────────────
  String get searchHint      => _t('Search village, city, district...', 'गांव, शहर, जिला खोजें...', 'गाव, शहर, जिल्हा शोधा...', 'ಗ್ರಾಮ, ನಗರ, ಜಿಲ್ಲೆ ಹುಡುಕಿ...', 'கிராமம், நகரம், மாவட்டம் தேடவும்...');
  String get useMyLocation   => _t('Use My Current Location', 'मेरी वर्तमान स्थिति उपयोग करें', 'माझे सध्याचे स्थान वापरा', 'ನನ್ನ ಪ್ರಸ್ತುತ ಸ್ಥಳ ಬಳಸಿ', 'எனது தற்போதைய இருப்பிடத்தை பயன்படுத்தவும்');
  String get navigateToGps   => _t('Navigate map to your GPS position', 'GPS स्थिति पर नेविगेट करें', 'GPS स्थानावर जा', 'GPS ಸ್ಥಾನಕ್ಕೆ ಹೋಗಿ', 'GPS இருப்பிடத்திற்கு செல்லவும்');
  String get drawYourPlot    => _t('Draw Your Plot', 'अपना प्लॉट बनाएं', 'तुमचा प्लॉट काढा', 'ನಿಮ್ಮ ಪ್ಲಾಟ್ ಚಿತ್ರಿಸಿ', 'உங்கள் நிலத்தை வரையவும்');

  // ── Profile ───────────────────────────────────────────────────────────
  String get plots           => _t('Plots',  'प्लॉट',  'प्लॉट',  'ಪ್ಲಾಟ್‌ಗಳು', 'நிலங்கள்');
  String get status          => _t('Status', 'स्थिति', 'स्थिती', 'ಸ್ಥಿತಿ', 'நிலை');
  String get active          => _t('Active', 'सक्रिय', 'सक्रिय', 'ಸಕ್ರಿಯ', 'செயலில்');
  String get app             => _t('App',    'ऐप',     'अ‍ॅप',    'ಆ್ಯಪ್', 'ஆப்');

  // ── Registration ─────────────────────────────────────────────────────
  String get firstName       => _t('First Name',     'पहला नाम',       'पहिले नाव',      'ಮೊದಲ ಹೆಸರು', 'முதல் பெயர்');
  String get lastName        => _t('Last Name',      'अंतिम नाम',      'आडनाव',           'ಕೊನೆಯ ಹೆಸರು', 'கடைசி பெயர்');
  String get username        => _t('Username',       'उपयोगकर्ता नाम', 'वापरकर्ता नाव',  'ಬಳಕೆದಾರ ಹೆಸರು', 'பயனர் பெயர்');
  String get email           => _t('Email',          'ईमेल',            'ईमेल',            'ಇಮೇಲ್', 'மின்னஞ்சல்');
  String get password        => _t('Password',       'पासवर्ड',         'पासवर्ड',         'ಪಾಸ್‌ವರ್ಡ್', 'கடவுச்சொல்');
  String get phoneNumber     => _t('Phone Number',   'फोन नंबर',        'फोन नंबर',        'ಫೋನ್ ನಂಬರ್', 'தொலைபேசி எண்');
  String get village         => _t('Village',        'गांव',            'गाव',             'ಗ್ರಾಮ', 'கிராமம்');
  String get taluka          => _t('Taluka',         'तालुका',          'तालुका',          'ತಾಲೂಕ', 'தாலுகா');
  String get district        => _t('District',       'जिला',            'जिल्हा',          'ಜಿಲ್ಲೆ', 'மாவட்டம்');
  String get state           => _t('State',          'राज्य',           'राज्य',           'ರಾಜ್ಯ', 'மாநிலம்');

  // ── Registration ─────────────────────────────────────────────────────
  String get registerYourFace    => _t('Register Your Face',    'अपना चेहरा दर्ज करें',   'तुमचा चेहरा नोंदवा',     'ನಿಮ್ಮ ಮುಖ ನೋಂದಣಿ ಮಾಡಿ', 'உங்கள் முகத்தை பதிவு செய்யவும்');
  String get oneTapLogin         => _t('For one-tap login in the future', 'भविष्य में एक-टैप लॉगिन के लिए', 'भविष्यात एक-टॅप लॉगिनसाठी', 'ಭವಿಷ್ಯದಲ್ಲಿ ಒಂದು-ಟ್ಯಾಪ್ ಲಾಗಿನ್‌ಗಾಗಿ', 'எதிர்காலத்தில் ஒரு-தட்டு உள்நுழைவிற்காக');
  String get skip                => _t('Skip →',                'छोड़ें →',                 'वगळा →',                  'ಬಿಟ್ಟುಬಿಡಿ →', 'தவிர்க்க →');
  String get optionalFaceLater   => _t('OPTIONAL — You can register later from Profile Settings', 'वैकल्पिक — बाद में प्रोफाइल सेटिंग्स से दर्ज करें', 'ऐच्छिक — नंतर प्रोफाइल सेटिंग्जमधून नोंदवा', 'ಐಚ್ಛಿಕ — ನಂತರ ಪ್ರೊಫೈಲ್ ಸೆಟ್ಟಿಂಗ್‌ಗಳಿಂದ ನೋಂದಣಿ ಮಾಡಿ', 'விருப்பம் — பின்னர் சுயவிவர அமைப்புகளில் இருந்து பதிவு செய்யலாம்');
  String get registration        => _t('Registration',          'पंजीकरण',                 'नोंदणी',                  'ನೋಂದಣಿ', 'பதிவு');
  String get createFarmerAccount => _t('CREATE YOUR FARMER ACCOUNT', 'अपना किसान खाता बनाएं', 'तुमचे शेतकरी खाते तयार करा', 'ನಿಮ್ಮ ರೈತ ಖಾತೆ ರಚಿಸಿ', 'உங்கள் விவசாயி கணக்கை உருவாக்கவும்');
  String get cropDetails         => _t('Crop Details',          'फसल विवरण',               'पिकाचे तपशील',           'ಬೆಳೆ ವಿವರಗಳು', 'பயிர் விவரங்கள்');
  String get primaryFieldInfo    => _t('PRIMARY FIELD INFORMATION', 'प्राथमिक खेत जानकारी', 'प्राथमिक शेत माहिती',   'ಪ್ರಾಥಮಿಕ ಹೊಲ ಮಾಹಿತಿ', 'முதன்மை வயல் தகவல்');

  // ── Add Plot ──────────────────────────────────────────────────────────
  String get addCropDetails      => _t('ADD CROP DETAILS',      'फसल विवरण जोड़ें',        'पिकाचे तपशील जोडा',      'ಬೆಳೆ ವಿವರಗಳನ್ನು ಸೇರಿಸಿ', 'பயிர் விவரங்களை சேர்க்கவும்');
  String get cropSpacing         => _t('CROP SPACING',          'फसल दूरी',                'पिकाचे अंतर',             'ಬೆಳೆ ಅಂತರ', 'பயிர் இடைவெளி');
  String get suggestedForCrop    => _t('Suggested for crop:',   'फसल के लिए सुझाव:',       'पिकासाठी सुचवलेले:',     'ಬೆಳೆಗಾಗಿ ಸೂಚಿಸಲಾಗಿದೆ:', 'பயிருக்கு பரிந்துரைக்கப்பட்டது:');
  String get preview             => _t('Preview',               'पूर्वावलोकन',             'पूर्वावलोकन',             'ಮುನ್ನೋಟ', 'முன்னோட்டம்');
  String get cm                  => _t('cm',                    'सेमी',                    'सेमी',                    'ಸೆಂ.ಮೀ', 'செ.மீ');

  // ── Measure ───────────────────────────────────────────────────────────
  String get save                => _t('Save',                  'सहेजें',                  'जतन करा',                 'ಉಳಿಸಿ', 'சேமி');
  String get savedMeasurements   => _t('Saved Measurements',    'सहेजे गए माप',            'जतन केलेले मोजमाप',      'ಉಳಿಸಿದ ಅಳತೆಗಳು', 'சேமிக்கப்பட்ட அளவீடுகள்');
  String get distance            => _t('Distance',              'दूरी',                    'अंतर',                    'ದೂರ', 'தூரம்');
  String get area                => _t('Area',                  'क्षेत्रफल',               'क्षेत्रफळ',               'ವಿಸ್ತೀರ್ಣ', 'பரப்பளவு');
  String get tractorPath         => _t('Tractor Path',          'ट्रैक्टर मार्ग',          'ट्रॅक्टर मार्ग',          'ಟ್ರ್ಯಾಕ್ಟರ್ ಮಾರ್ಗ', 'டிராக்டர் பாதை');
  String get spacing             => _t('Spacing',               'दूरी/अंतर',               'अंतर',                    'ಅಂತರ', 'இடைவெளி');
  String get tapPoints           => _t('Tap at least 2 points', 'कम से कम 2 बिंदु टैप करें', 'किमान 2 बिंदू टॅप करा', 'ಕನಿಷ್ಠ 2 ಬಿಂದುಗಳನ್ನು ಟ್ಯಾಪ್ ಮಾಡಿ', 'குறைந்தது 2 புள்ளிகளை தட்டவும்');
  String get tapTwoPlants        => _t('Tap 2 plants',          '2 पौधे टैप करें',         '2 झाडे टॅप करा',         '2 ಗಿಡಗಳನ್ನು ಟ್ಯಾಪ್ ಮಾಡಿ', '2 செடிகளை தட்டவும்');

  // ── Insights ──────────────────────────────────────────────────────────
  String get farmInsights        => _t('Farm Insights',         'खेत अंतर्दृष्टि',         'शेत अंतर्दृष्टी',        'ಫಾರ್ಮ್ ಒಳನೋಟ', 'பண்ணை நுண்ணறிவு');
  String get aiPoweredIntel      => _t('CropO-powered field intelligence · Live data', 'CropO-संचालित खेत बुद्धिमत्ता · लाइव डेटा', 'CropO-चालित शेत बुद्धिमत्ता · थेट डेटा', 'CropO-ಚಾಲಿತ ಹೊಲ ಬುದ್ಧಿಮತ್ತೆ · ನೇರ ಡೇಟಾ', 'CropO-இயங்கும் வயல் நுண்ணறிவு · நேரடி தரவு');
  String get findNearbyStorage   => _t('Find Nearby Storage',   'नजदीकी भंडारण खोजें',    'जवळचे साठवण शोधा',       'ಹತ್ತಿರದ ಶೇಖರಣೆ ಹುಡುಕಿ', 'அருகிலுள்ள சேமிப்பகத்தை கண்டறியவும்');
  String get soilMoistureLevels  => _t('Soil Moisture Levels',  'मिट्टी नमी स्तर',         'माती ओलावा पातळी',       'ಮಣ್ಣಿನ ತೇವಾಂಶ ಮಟ್ಟ', 'மண் ஈரப்பத அளவுகள்');
  String get applyRecommendation => _t('Apply Recommendation',  'सिफारिश लागू करें',       'शिफारस लागू करा',        'ಶಿಫಾರಸ್ ಅನ್ವಯಿಸಿ', 'பரிந்துரையை பயன்படுத்தவும்');
  String get noPestAlerts        => _t('No pest alerts for this field', 'इस खेत के लिए कोई कीट अलर्ट नहीं', 'या शेतासाठी कीड अलर्ट नाही', 'ಈ ಹೊಲಕ್ಕೆ ಕೀಟ ಎಚ್ಚರಿಕೆ ಇಲ್ಲ', 'இந்த வயலுக்கு பூச்சி எச்சரிக்கை இல்லை');
  String get gotIt               => _t('Got it',                'समझ गया',                 'समजले',                   'ಅರ್ಥವಾಯಿತು', 'புரிந்தது');
  String get retry               => _t('Retry',                 'पुनः प्रयास करें',        'पुन्हा प्रयत्न करा',     'ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ', 'மீண்டும் முயற்சிக்கவும்');
  String get search              => _t('Search',                'खोजें',                   'शोधा',                    'ಹುಡುಕಿ', 'தேடு');
  String get live                => _t('LIVE',                  'लाइव',                    'थेट',                     'ನೇರ', 'நேரடி');

  // ── Side Panels ───────────────────────────────────────────────────────
  String get overallSoilHealth   => _t('OVERALL SOIL HEALTH',   'समग्र मिट्टी स्वास्थ्य',  'एकूण माती आरोग्य',       'ಒಟ್ಟಾರೆ ಮಣ್ಣಿನ ಆರೋಗ್ಯ', 'ஒட்டுமொத்த மண் ஆரோக்கியம்');
  String get soilHealthTrends    => _t('Soil Health Trends',    'मिट्टी स्वास्थ्य रुझान',  'माती आरोग्य ट्रेंड',     'ಮಣ್ಣಿನ ಆರೋಗ್ಯ ಪ್ರವೃತ್ತಿ', 'மண் ஆரோக்கிய போக்குகள்');
  String get last7Days           => _t('Last 7 Days',           'पिछले 7 दिन',              'मागील 7 दिवस',           'ಕಳೆದ 7 ದಿನಗಳು', 'கடந்த 7 நாட்கள்');
  String get aiActionPlan        => _t("CROPO'S ACTION PLAN",        'CropO कार्य योजना',           'CropO कृती योजना',           'CropO ಕ್ರಿಯಾ ಯೋಜನೆ', 'CropO செயல் திட்டம்');
  String get microClimate        => _t('MICRO-CLIMATE',         'माइक्रो-क्लाइमेट',        'मायक्रो-क्लायमेट',       'ಮೈಕ್ರೋ-ಕ್ಲೈಮೇಟ್', 'மைக்ரோ-காலநிலை');
  String get myLandsTitle        => _t('My Lands',              'मेरी जमीनें',              'माझ्या जमिनी',           'ನನ್ನ ಜಮೀನುಗಳು', 'எனது நிலங்கள்');
  String get registerNewPlot     => _t('Register New Plot',     'नया प्लॉट दर्ज करें',     'नवीन प्लॉट नोंदवा',      'ಹೊಸ ಪ್ಲಾಟ್ ನೋಂದಣಿ ಮಾಡಿ', 'புதிய நிலத்தை பதிவு செய்யவும்');
  String get deletePlot          => _t('Delete Plot',           'प्लॉट हटाएं',             'प्लॉट हटवा',              'ಪ್ಲಾಟ್ ಅಳಿಸಿ', 'நிலத்தை நீக்கு');
  String get cancel              => _t('Cancel',                'रद्द करें',               'रद्द करा',                'ರದ್ದುಮಾಡಿ', 'ரத்து செய்');
  String get delete              => _t('Delete',                'हटाएं',                   'हटवा',                    'ಅಳಿಸಿ', 'நீக்கு');
  String get markResolved        => _t('Mark Issue as Resolved','समस्या हल के रूप में चिह्नित करें', 'समस्या निराकरण म्हणून चिन्हांकित करा', 'ಸಮಸ್ಯೆಯನ್ನು ಪರಿಹರಿಸಿದಂತೆ ಗುರುತಿಸಿ', 'சிக்கலை தீர்க்கப்பட்டதாக குறிக்கவும்');
  String get marketTrends        => _t('Market Trends',         'बाजार रुझान',             'बाजार ट्रेंड',            'ಮಾರುಕಟ್ಟೆ ಪ್ರವೃತ್ತಿ', 'சந்தை போக்குகள்');
  String get smartScanner        => _t('SMART SCANNER',         'स्मार्ट स्कैनर',          'स्मार्ट स्कॅनर',          'ಸ್ಮಾರ್ಟ್ ಸ್ಕ್ಯಾನರ್', 'ஸ்மார்ட் ஸ்கேனர்');
  String get takePhoto           => _t('Take Photo',            'फ़ोटो लें',               'फोटो काढा',               'ಫೋಟೋ ತೆಗೆಯಿರಿ', 'புகைப்படம் எடுக்கவும்');
  String get uploadFromGallery   => _t('Upload from Gallery',   'गैलरी से अपलोड करें',    'गॅलरीमधून अपलोड करा',   'ಗ್ಯಾಲರಿಯಿಂದ ಅಪ್‌ಲೋಡ್ ಮಾಡಿ', 'கேலரியில் இருந்து பதிவேற்றவும்');
  String get analyzing           => _t('Analyzing...',          'विश्लेषण हो रहा है...',   'विश्लेषण होत आहे...',   'ವಿಶ್ಲೇಷಿಸಲಾಗುತ್ತಿದೆ...', 'பகுப்பாய்வு செய்யப்படுகிறது...');
  String get scanAnother         => _t('Scan Another',          'दूसरा स्कैन करें',        'आणखी स्कॅन करा',         'ಇನ್ನೊಂದು ಸ್ಕ್ಯಾನ್ ಮಾಡಿ', 'மற்றொன்றை ஸ்கேன் செய்யவும்');
  String get activeStrategy      => _t('ACTIVE STRATEGY',       'सक्रिय रणनीति',           'सक्रिय धोरण',             'ಸಕ್ರಿಯ ತಂತ್ರ', 'செயலில் உள்ள உத்தி');

  // ── Market & Storage ─────────────────────────────────────────────────
  String get marketStorage       => _t('Market & Storage',      'बाजार और भंडारण',         'बाजार आणि साठवण',        'ಮಾರುಕಟ್ಟೆ ಮತ್ತು ಶೇಖರಣೆ', 'சந்தை மற்றும் சேமிப்பு');
  String get trustedWarehouses   => _t('Our Trusted Warehouses', 'हमारे विश्वसनीय गोदाम',  'आमची विश्वासू गोदामे',   'ನಮ್ಮ ವಿಶ್ವಾಸಾರ್ಹ ಗೋದಾಮುಗಳು', 'எங்கள் நம்பகமான கிடங்குகள்');
  String get requested           => _t('Requested',             'अनुरोध किया',             'विनंती केलेले',           'ವಿನಂತಿಸಲಾಗಿದೆ', 'கோரப்பட்டது');
  String get noWarehousesFound   => _t('No registered warehouses found', 'कोई पंजीकृत गोदाम नहीं मिला', 'कोणतेही नोंदणीकृत गोदाम सापडले नाही', 'ನೋಂದಾಯಿತ ಗೋದಾಮುಗಳು ಕಂಡುಬಂದಿಲ್ಲ', 'பதிவு செய்யப்பட்ட கிடங்குகள் இல்லை');
  String get searchRadius        => _t('Search Radius',         'खोज त्रिज्या',            'शोध त्रिज्या',            'ಹುಡುಕಾಟ ತ್ರಿಜ್ಯ', 'தேடல் ஆரம்');
  String get navigate            => _t('Navigate',              'नेविगेट करें',            'नेव्हिगेट करा',           'ನ್ಯಾವಿಗೇಟ್ ಮಾಡಿ', 'வழிசெலுத்து');
  String get copyAddress         => _t('Copy Address',          'पता कॉपी करें',           'पत्ता कॉपी करा',         'ವಿಳಾಸ ನಕಲಿಸಿ', 'முகவரியை நகலெடுக்கவும்');
  String get addressCopied       => _t('Address copied',        'पता कॉपी किया गया',       'पत्ता कॉपी केला',        'ವಿಳಾಸ ನಕಲಿಸಲಾಗಿದೆ', 'முகவரி நகலெடுக்கப்பட்டது');

  // ── Warehouse Manager ─────────────────────────────────────────────────
  String get warehouseManager    => _t('Warehouse Manager',     'गोदाम प्रबंधक',           'गोदाम व्यवस्थापक',       'ಗೋದಾಮು ನಿರ್ವಾಹಕ', 'கிடங்கு மேலாளர்');
  String get registerWarehouse   => _t('Register Warehouse',    'गोदाम दर्ज करें',         'गोदाम नोंदवा',            'ಗೋದಾಮು ನೋಂದಣಿ ಮಾಡಿ', 'கிடங்கை பதிவு செய்யவும்');
  String get loginToDashboard    => _t('Login to Dashboard',    'डैशबोर्ड में लॉगिन करें', 'डॅशबोर्डवर लॉगिन करा',  'ಡ್ಯಾಶ್‌ಬೋರ್ಡ್‌ಗೆ ಲಾಗಿನ್ ಮಾಡಿ', 'டாஷ்போர்டில் உள்நுழையவும்');
  String get farmerDirectory     => _t('Farmer Directory',      'किसान निर्देशिका',         'शेतकरी निर्देशिका',      'ರೈತ ಡೈರೆಕ್ಟರಿ', 'விவசாயி அடைவு');
  String get addRacks            => _t('Add Racks',             'रैक जोड़ें',              'रॅक जोडा',                'ರ್ಯಾಕ್‌ಗಳನ್ನು ಸೇರಿಸಿ', 'ரேக்குகளை சேர்க்கவும்');
  String get warehouseRacks      => _t('Warehouse Racks',       'गोदाम रैक',               'गोदाम रॅक',               'ಗೋದಾಮು ರ್ಯಾಕ್‌ಗಳು', 'கிடங்கு ரேக்குகள்');
  String get noRacksYet          => _t('No racks yet',          'अभी कोई रैक नहीं',        'अद्याप रॅक नाहीत',       'ಇನ್ನೂ ರ್ಯಾಕ್‌ಗಳಿಲ್ಲ', 'இன்னும் ரேக்குகள் இல்லை');
  String get noBookingRequests   => _t('No booking requests',   'कोई बुकिंग अनुरोध नहीं',  'कोणतेही बुकिंग विनंती नाहीत', 'ಯಾವುದೇ ಬುಕಿಂಗ್ ವಿನಂತಿಗಳಿಲ್ಲ', 'முன்பதிவு கோரிக்கைகள் இல்லை');
  String get couldNotLoadFarmers => _t('Could not load farmers', 'किसान लोड नहीं हो सके',  'शेतकरी लोड होऊ शकले नाहीत', 'ರೈತರನ್ನು ಲೋಡ್ ಮಾಡಲು ಸಾಧ್ಯವಾಗಲಿಲ್ಲ', 'விவசாயிகளை ஏற்ற முடியவில்லை');
  String get noFarmersFound      => _t('No farmers found',      'कोई किसान नहीं मिला',     'कोणताही शेतकरी आढळला नाही', 'ಯಾವುದೇ ರೈತರು ಕಂಡುಬಂದಿಲ್ಲ', 'விவசாயிகள் கிடைக்கவில்லை');
  String get pullToRefresh       => _t('Pull down to refresh',  'रिफ्रेश करने के लिए खींचें', 'रिफ्रेश करण्यासाठी खाली खेचा', 'ರಿಫ್ರೆಶ್ ಮಾಡಲು ಕೆಳಗೆ ಎಳೆಯಿರಿ', 'புதுப்பிக்க கீழே இழுக்கவும்');
  String get updateRackStatus    => _t('Update Rack Status',    'रैक स्थिति अपडेट करें',   'रॅक स्थिती अपडेट करा',  'ರ್ಯಾಕ್ ಸ್ಥಿತಿ ಅಪ್‌ಡೇಟ್ ಮಾಡಿ', 'ரேக் நிலையை புதுப்பிக்கவும்');
  String get update              => _t('Update',                'अपडेट करें',              'अपडेट करा',               'ಅಪ್‌ಡೇಟ್ ಮಾಡಿ', 'புதுப்பிக்கவும்');

  // ── Path Log ─────────────────────────────────────────────────────────
  String get pathLog             => _t('PATH LOG',              'पथ लॉग',                  'मार्ग लॉग',               'ಮಾರ್ಗ ಲಾಗ್', 'பாதை பதிவு');
  String get noPathsSaved        => _t('No paths saved yet.',   'अभी कोई पथ सहेजा नहीं।', 'अद्याप कोणताही मार्ग जतन नाही.', 'ಇನ್ನೂ ಯಾವುದೇ ಮಾರ್ಗ ಉಳಿಸಲಾಗಿಲ್ಲ.', 'இன்னும் பாதைகள் சேமிக்கப்படவில்லை.');
  String get useMeasureTool      => _t('Use Measure tool to record paths.', 'मार्ग रिकॉर्ड करने के लिए माप उपकरण उपयोग करें.', 'मार्ग नोंदवण्यासाठी मापन साधन वापरा.', 'ಮಾರ್ಗಗಳನ್ನು ದಾಖಲಿಸಲು ಅಳತೆ ಸಾಧನ ಬಳಸಿ.', 'பாதைகளை பதிவு செய்ய அளவீட்டு கருவியை பயன்படுத்தவும்.');

  // ── Additional UI strings ─────────────────────────────────────────────
  String get fetchingLiveSoilData  => _t('Fetching live soil data…',        'लाइव मिट्टी डेटा प्राप्त हो रहा है…', 'थेट माती डेटा मिळवत आहे…',    'ನೇರ ಮಣ್ಣಿನ ಡೇಟಾ ತರಲಾಗುತ್ತಿದೆ…', 'நேரடி மண் தரவு பெறப்படுகிறது…');
  String get realTimeSatellite     => _t('Real-time satellite analysis',     'रियल-टाइम उपग्रह विश्लेषण',          'रिअल-टाइम उपग्रह विश्लेषण',   'ರಿಯಲ್-ಟೈಮ್ ಉಪಗ್ರಹ ವಿಶ್ಲೇಷಣೆ', 'நேரடி செயற்கைக்கோள் பகுப்பாய்வு');
  String get perQuintal            => _t('Per Quintal',                      'प्रति क्विंटल',                       'प्रति क्विंटल',                'ಪ್ರತಿ ಕ್ವಿಂಟಲ್', 'ஒரு குவிண்டால்');
  String get confidence            => _t('Confidence',                       'विश्वास',                             'आत्मविश्वास',                  'ವಿಶ್ವಾಸ', 'நம்பகத்தன்மை');
  String get fruitAnalysis         => _t('Fruit Analysis',                   'फल विश्लेषण',                         'फळ विश्लेषण',                  'ಹಣ್ಣಿನ ವಿಶ್ಲೇಷಣೆ', 'பழ பகுப்பாய்வு');
  String get totalFruitsDetected   => _t('Total Fruits Detected',            'कुल फल पाए गए',                       'एकूण फळे आढळली',               'ಒಟ್ಟು ಹಣ್ಣುಗಳು ಪತ್ತೆ', 'கண்டறியப்பட்ட மொத்த பழங்கள்');
  String get healthScore           => _t('Health Score',                     'स्वास्थ्य स्कोर',                     'आरोग्य स्कोर',                 'ಆರೋಗ್ಯ ಸ್ಕೋರ್', 'ஆரோக்கிய மதிப்பெண்');
  String get reset                 => _t('Reset',                            'रीसेट',                               'रीसेट',                        'ರೀಸೆಟ್', 'மீட்டமை');
  String get places                => _t('Places',                           'स्थान',                               'ठिकाणे',                       'ಸ್ಥಳಗಳು', 'இடங்கள்');
  String get loadingWarehouses     => _t('Loading registered warehouses…',   'पंजीकृत गोदाम लोड हो रहे हैं…',     'नोंदणीकृत गोदामे लोड होत आहेत…', 'ನೋಂದಾಯಿತ ಗೋದಾಮುಗಳನ್ನು ಲೋಡ್ ಮಾಡಲಾಗುತ್ತಿದೆ…', 'பதிவு செய்யப்பட்ட கிடங்குகள் ஏற்றப்படுகின்றன…');
  String get noWarehousesRegistered => _t('No warehouses are registered in the system yet.', 'सिस्टम में अभी कोई गोदाम पंजीकृत नहीं है।', 'सिस्टममध्ये अद्याप कोणतेही गोदाम नोंदणीकृत नाही.', 'ಸಿಸ್ಟಮ್‌ನಲ್ಲಿ ಇನ್ನೂ ಯಾವುದೇ ಗೋದಾಮು ನೋಂದಣಿಯಾಗಿಲ್ಲ.', 'கணினியில் இன்னும் கிடங்குகள் பதிவு செய்யப்படவில்லை.');
  String get requestRackStorage    => _t('Request Rack Storage',             'रैक स्टोरेज अनुरोध करें',            'रॅक स्टोरेज विनंती करा',      'ರ್ಯಾಕ್ ಸ್ಟೋರೇಜ್ ವಿನಂತಿಸಿ', 'ரேக் சேமிப்பகத்தை கோரவும்');
  String get submitRequest         => _t('Submit Request',                   'अनुरोध सबमिट करें',                   'विनंती सबमिट करा',             'ವಿನಂತಿ ಸಲ್ಲಿಸಿ', 'கோரிக்கையை சமர்ப்பிக்கவும்');
  String get ok                    => _t('OK',                               'ठीक है',                              'ठीक आहे',                      'ಸರಿ', 'சரி');
  String get request               => _t('Request',                          'अनुरोध',                              'विनंती',                       'ವಿನಂತಿ', 'கோரிக்கை');
  String get storeManageCrops      => _t('Store and manage crops from nearby farmers.', 'नजदीकी किसानों की फसल संग्रहीत और प्रबंधित करें।', 'जवळच्या शेतकऱ्यांच्या पिकांची साठवण आणि व्यवस्थापन करा.', 'ಹತ್ತಿರದ ರೈತರ ಬೆಳೆಗಳನ್ನು ಸಂಗ್ರಹಿಸಿ ಮತ್ತು ನಿರ್ವಹಿಸಿ.', 'அருகிலுள்ள விவசாயிகளின் பயிர்களை சேமித்து நிர்வகிக்கவும்.');
  String get warehouseLogin        => _t('Warehouse Login',                  'गोदाम लॉगिन',                         'गोदाम लॉगिन',                  'ಗೋದಾಮು ಲಾಗಿನ್', 'கிடங்கு உள்நுழைவு');
  String get loginBtn              => _t('Login',                            'लॉगिन',                               'लॉगिन',                        'ಲಾಗಿನ್', 'உள்நுழை');
  String get statusLabel           => _t('Status',                           'स्थिति',                              'स्थिती',                       'ಸ್ಥಿತಿ', 'நிலை');
  String get empty                 => _t('EMPTY',                            'खाली',                                'रिकामे',                       'ಖಾಲಿ', 'காலி');
  String get book                  => _t('BOOK',                             'बुक करें',                            'बुक करा',                      'ಬುಕ್ ಮಾಡಿ', 'முன்பதிவு செய்');
  String get reject                => _t('Reject',                           'अस्वीकार करें',                       'नाकारा',                       'ತಿರಸ್ಕರಿಸಿ', 'நிராகரி');
  String get accept                => _t('Accept',                           'स्वीकार करें',                        'स्वीकारा',                     'ಸ್ವೀಕರಿಸಿ', 'ஏற்றுக்கொள்');
  String get fieldStatus           => _t('Field Status',                     'खेत स्थिति',                          'शेत स्थिती',                   'ಹೊಲದ ಸ್ಥಿತಿ', 'வயல் நிலை');
  String get mapType               => _t('Map Type',                         'मानचित्र प्रकार',                     'नकाशा प्रकार',                 'ನಕ್ಷೆ ವಿಧ', 'வரைபட வகை');
  String get layers                => _t('Layers',                           'परतें',                               'थर',                           'ಪದರಗಳು', 'அடுக்குகள்');
  String get clearPin              => _t('Clear Pin',                        'पिन हटाएं',                           'पिन काढा',                     'ಪಿನ್ ತೆಗೆಯಿರಿ', 'பின்னை அழிக்கவும்');
  String get setUp                 => _t('SET UP',                           'सेट करें',                            'सेट करा',                      'ಸೆಟ್ ಅಪ್', 'அமைக்கவும்');
  String get deleteAccount         => _t('Delete Account',                   'खाता हटाएं',                          'खाते हटवा',                    'ಖಾತೆ ಅಳಿಸಿ', 'கணக்கை நீக்கு');
  String get enterPasswordConfirm  => _t('Enter your password to confirm:',  'पुष्टि के लिए अपना पासवर्ड दर्ज करें:', 'पुष्टी करण्यासाठी तुमचा पासवर्ड टाका:', 'ದೃಢಪಡಿಸಲು ನಿಮ್ಮ ಪಾಸ್‌ವರ್ಡ್ ನಮೂದಿಸಿ:', 'உறுதிப்படுத்த உங்கள் கடவுச்சொல்லை உள்ளிடவும்:');
  String get yesDelete             => _t('Yes, Delete',                      'हाँ, हटाएं',                          'होय, हटवा',                    'ಹೌದು, ಅಳಿಸಿ', 'ஆம், நீக்கு');
  String get evapotranspiration    => _t('Evapotranspiration',               'वाष्पोत्सर्जन',                        'बाष्पोत्सर्जन',                'ಆವಿಯಾಗುವಿಕೆ', 'ஆவியாதல்-நீராவியாதல்');
  String get fieldStats            => _t('Field Stats',                      'खेत आँकड़े',                          'शेत आकडेवारी',                'ಹೊಲದ ಅಂಕಿ-ಅಂಶ', 'வயல் புள்ளிவிவரங்கள்');
  String get optimal               => _t('Optimal: 60–80%',                  'इष्टतम: 60–80%',                      'इष्टतम: 60–80%',               'ಅತ್ಯುತ್ತಮ: 60–80%', 'உகந்தது: 60–80%');

  // ── API / Technical status ────────────────────────────────────────────
  String get bookingFailed      => _t('Booking failed (server error)', 'बुकिंग विफल (सर्वर त्रुटि)', 'बुकिंग अयशस्वी (सर्व्हर त्रुटी)', 'ಬುಕಿಂಗ್ ವಿಫಲವಾಯಿತು (ಸರ್ವರ್ ದೋಷ)', 'முன்பதிவு தோல்வியடைந்தது (சர்வர் பிழை)');
  String get aiActionPlanLabel  => _t("CropO's Action Plan",  'CropO कार्य योजना',    'CropO कृती योजना',     'CropO ಕ್ರಿಯಾ ಯೋಜನೆ', 'CropO செயல் திட்டம்');
  String get apiUnreachable     => _t('CropO Unreachable', 'CropO पहुंचयोग्य नहीं', 'CropO पोहोचण्यायोग्य नाही', 'CropO ತಲುಪಲು ಸಾಧ್ಯವಿಲ್ಲ', 'CropO ஐ அடைய முடியவில்லை');
  String get connectingGrapeApi => _t('Connecting to CropO…', 'CropO से कनेक्ट हो रहा है…', 'CropO शी कनेक्ट होत आहे…', 'CropO ಗೆ ಸಂಪರ್ಕಿಸಲಾಗುತ್ತಿದೆ…', 'CropO உடன் இணைக்கப்படுகிறது…');
  String get sendingToGrapeApi  => _t('Uploading and analyzing…', 'अपलोड और विश्लेषण हो रहा है…', 'अपलोड आणि विश्लेषण होत आहे…', 'ಅಪ್‌ಲೋಡ್ ಮಾಡಿ ವಿಶ್ಲೇಷಿಸಲಾಗುತ್ತಿದೆ…', 'பதிவேற்றி பகுப்பாய்வு செய்யப்படுகிறது…');
  String get yoloRunning        => _t('Detection running on server', 'डिटेक्शन सर्वर पर चल रहा है', 'डिटेक्शन सर्व्हरवर चालू आहे', 'ಪತ್ತೆ ಸರ್ವರ್‌ನಲ್ಲಿ ಚಲಿಸುತ್ತಿದೆ', 'கண்டறிதல் சர்வரில் இயங்குகிறது');
  String get annotatedProcessed => _t('Annotated video processed on server', 'एनोटेटेड वीडियो सर्वर पर प्रोसेस किया गया', 'एनोटेटेड व्हिडिओ सर्व्हरवर प्रोसेस केला', 'ಎನೋಟೇಟೆಡ್ ವೀಡಿಯೊ ಸರ್ವರ್‌ನಲ್ಲಿ ಸಂಸ್ಕರಿಸಲಾಗಿದೆ', 'குறிப்புகள் இடப்பட்ட வீடியோ சர்வரில் செயலாக்கப்பட்டது');
  String get liveApi            => _t('LIVE · API',      'लाइव · API',        'थेट · API',         'ನೇರ · API', 'நேரடி · API');
}
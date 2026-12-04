/// Static registration-form copy for languages offered on the signup screen.
/// Codes: en, hi, mr, kn, ta, te, or (Odia). Independent of Gemini `tr()` so
/// placeholders/labels are available immediately when the farmer picks a language.
class RegistrationStrings {
  final String code;
  const RegistrationStrings(this.code);

  static const supported = <String, String>{
    'en': 'English',
    'hi': 'हिंदी',
    'mr': 'मराठी',
    'kn': 'ಕನ್ನಡ',
    'ta': 'தமிழ்',
    'te': 'తెలుగు',
    'or': 'ଓଡ଼ିଆ',
    'ml': 'മലയാളം',
    'gu': 'ગુજરાતી',
  };

  /// Values the farmer Django API expects for `language`
  /// (POST register + PATCH /api/farmers/profile/language/).
  static const backendNames = <String, String>{
    'en': 'English',
    'hi': 'Hindi',
    'mr': 'Marathi',
    'ta': 'Tamil',
    'te': 'Telugu',
    'or': 'Odia',
    'kn': 'Kannada',
    'ml': 'Malayalam',
    'gu': 'Gujarati',
  };

  static String backendNameForCode(String code) =>
      backendNames[code] ?? 'English';

  static String? codeForBackendName(String name) {
    final lower = name.trim().toLowerCase();
    for (final e in backendNames.entries) {
      if (e.value.toLowerCase() == lower) return e.key;
    }
    return null;
  }

  static RegistrationStrings of(String code) =>
      RegistrationStrings(supported.containsKey(code) ? code : 'en');

  String _t({
    required String en,
    required String hi,
    required String mr,
    required String kn,
    required String ta,
    required String te,
    required String or,
  }) {
    switch (code) {
      case 'hi':
        return hi;
      case 'mr':
        return mr;
      case 'kn':
        return kn;
      case 'ta':
        return ta;
      case 'te':
        return te;
      case 'or':
        return or;
      default:
        return en;
    }
  }

  String get registration => _t(
        en: 'Registration',
        hi: 'पंजीकरण',
        mr: 'नोंदणी',
        kn: 'ನೋಂದಣಿ',
        ta: 'பதிவு',
        te: 'నమోదు',
        or: 'ପଞ୍ଜୀକରଣ',
      );

  String get createFarmerAccount => _t(
        en: 'CREATE YOUR FARMER ACCOUNT',
        hi: 'अपना किसान खाता बनाएं',
        mr: 'तुमचे शेतकरी खाते तयार करा',
        kn: 'ನಿಮ್ಮ ರೈತ ಖಾತೆಯನ್ನು ರಚಿಸಿ',
        ta: 'உங்கள் விவசாயி கணக்கை உருவாக்கவும்',
        te: 'మీ రైతు ఖాతాను సృష్టించండి',
        or: 'ଆପଣଙ୍କ କୃଷକ ଖାତା ତିଆରି କରନ୍ତୁ',
      );

  String get language => _t(
        en: 'Language',
        hi: 'भाषा',
        mr: 'भाषा',
        kn: 'ಭಾಷೆ',
        ta: 'மொழி',
        te: 'భాష',
        or: 'ଭାଷା',
      );

  String get profilePhoto => _t(
        en: 'PROFILE PHOTO',
        hi: 'प्रोफ़ाइल फ़ोटो',
        mr: 'प्रोफाइल फोटो',
        kn: 'ಪ್ರೊಫೈಲ್ ಫೋಟೋ',
        ta: 'சுயவிவர புகைப்படம்',
        te: 'ప్రొఫైల్ ఫోటో',
        or: 'ପ୍ରୋଫାଇଲ୍ ଫଟୋ',
      );

  String get profilePhotoHint => _t(
        en: 'A clear photo of your face — shown on your profile and to warehouses you book with. Optional, add it later if you skip now.',
        hi: 'अपने चेहरे की स्पष्ट तस्वीर — प्रोफ़ाइल और गोदाम बुकिंग में दिखेगी। वैकल्पिक है, बाद में जोड़ सकते हैं।',
        mr: 'तुमच्या चेहऱ्याचा स्पष्ट फोटो — प्रोफाइल आणि गोदाम बुकिंगमध्ये दिसेल. ऐच्छिक आहे, नंतर जोडू शकता.',
        kn: 'ನಿಮ್ಮ ಮುಖದ ಸ್ಪಷ್ಟ ಫೋಟೋ — ನಿಮ್ಮ ಪ್ರೊಫೈಲ್‌ನಲ್ಲಿ ಮತ್ತು ನೀವು ಬುಕ್ ಮಾಡುವ ವೇರ್‌ಹೌಸ್‌ಗಳಿಗೆ ಕಾಣಿಸುತ್ತದೆ. ಐಚ್ಛಿಕ; ಈಗ ಬಿಟ್ಟರೆ ನಂತರ ಸೇರಿಸಬಹುದು.',
        ta: 'உங்கள் முகத்தின் தெளிவான படம் — சுயவிவரம் மற்றும் கிடங்கு முன்பதிவில் காட்டப்படும். விருப்பத்தேர்வு, பின்னர் சேர்க்கலாம்.',
        te: 'మీ ముఖం స్పష్టంగా ఉన్న ఫోటో — ప్రొఫైల్ మరియు గోడౌన్ బుకింగ్‌లో కనిపిస్తుంది. ఐచ్ఛికం, తర్వాత జోడించవచ్చు.',
        or: 'ଆପଣଙ୍କ ମୁହଁର ସ୍ପଷ୍ଟ ଫଟୋ — ପ୍ରୋଫାଇଲ୍ ଏବଂ ଗୋଦାମ ବୁକିଂରେ ଦେଖାଯିବ। ବୈକଳ୍ପିକ, ପରେ ଯୋଡ଼ିପାରିବେ।',
      );

  String get addPhoto => _t(
        en: 'Add',
        hi: 'जोड़ें',
        mr: 'जोडा',
        kn: 'ಸೇರಿಸಿ',
        ta: 'சேர்',
        te: 'జోడించు',
        or: 'ଯୋଡ଼ନ୍ତୁ',
      );

  String get firstName => _t(
        en: 'First Name',
        hi: 'पहला नाम',
        mr: 'पहिले नाव',
        kn: 'ಮೊದಲ ಹೆಸರು',
        ta: 'முதல் பெயர்',
        te: 'మొదటి పేరు',
        or: 'ପ୍ରଥମ ନାମ',
      );

  String get lastName => _t(
        en: 'Last Name',
        hi: 'अंतिम नाम',
        mr: 'आडनाव',
        kn: 'ಕೊನೆಯ ಹೆಸರು',
        ta: 'கடைசி பெயர்',
        te: 'చివరి పేరు',
        or: 'ଶେଷ ନାମ',
      );

  String get username => _t(
        en: 'Username',
        hi: 'उपयोगकर्ता नाम',
        mr: 'वापरकर्तानाव',
        kn: 'ಬಳಕೆದಾರರ ಹೆಸರು',
        ta: 'பயனர்பெயர்',
        te: 'వినియోగదారు పేరు',
        or: 'ଉପଯୋଗକର୍ତ୍ତା ନାମ',
      );

  String get email => _t(
        en: 'Email Address',
        hi: 'ईमेल पता',
        mr: 'ईमेल पत्ता',
        kn: 'ಇಮೇಲ್ ವಿಳಾಸ',
        ta: 'மின்னஞ்சல் முகவரி',
        te: 'ఇమెయిల్ చిరునామా',
        or: 'ଇମେଲ୍ ଠିକଣା',
      );

  String get password => _t(
        en: 'Password',
        hi: 'पासवर्ड',
        mr: 'पासवर्ड',
        kn: 'ಪಾಸ್‌ವರ್ಡ್',
        ta: 'கடவுச்சொல்',
        te: 'పాస్‌వర్డ్',
        or: 'ପାସୱାର୍ଡ',
      );

  String get confirmPassword => _t(
        en: 'Confirm Password',
        hi: 'पासवर्ड की पुष्टि करें',
        mr: 'पासवर्डची पुष्टी करा',
        kn: 'ಪಾಸ್‌ವರ್ಡ್ ದೃಢೀಕರಿಸಿ',
        ta: 'கடவுச்சொல்லை உறுதிப்படுத்தவும்',
        te: 'పాస్‌వర్డ్ నిర్ధారించండి',
        or: 'ପାସୱାର୍ଡ ନିଶ୍ଚିତ କରନ୍ତୁ',
      );

  String get phone => _t(
        en: 'Phone Number',
        hi: 'फ़ोन नंबर',
        mr: 'फोन नंबर',
        kn: 'ಫೋನ್ ಸಂಖ್ಯೆ',
        ta: 'தொலைபேசி எண்',
        te: 'ఫోన్ నంబర్',
        or: 'ଫୋନ୍ ନମ୍ବର',
      );

  String get phoneHint => '+91XXXXXXXXXX';

  String get village => _t(
        en: 'Village',
        hi: 'गाँव',
        mr: 'गाव',
        kn: 'ಗ್ರಾಮ',
        ta: 'கிராமம்',
        te: 'గ్రామం',
        or: 'ଗାଁ',
      );

  String get taluka => _t(
        en: 'Taluka',
        hi: 'तालुका',
        mr: 'तालुका',
        kn: 'ತಾಲೂಕು',
        ta: 'தாலுகா',
        te: 'తాలూకా',
        or: 'ତାଲୁକା',
      );

  String get district => _t(
        en: 'District',
        hi: 'ज़िला',
        mr: 'जिल्हा',
        kn: 'ಜಿಲ್ಲೆ',
        ta: 'மாவட்டம்',
        te: 'జిల్లా',
        or: 'ଜିଲ୍ଲା',
      );

  String get state => _t(
        en: 'State',
        hi: 'राज्य',
        mr: 'राज्य',
        kn: 'ರಾಜ್ಯ',
        ta: 'மாநிலம்',
        te: 'రాష్ట్రం',
        or: 'ରାଜ୍ୟ',
      );

  String get cropDetails => _t(
        en: 'Crop Details',
        hi: 'फसल विवरण',
        mr: 'पिकाचे तपशील',
        kn: 'ಬೆಳೆ ವಿವರಗಳು',
        ta: 'பயிர் விவரங்கள்',
        te: 'పంట వివరాలు',
        or: 'ଫସଲ ବିବରଣୀ',
      );

  String get primaryFieldInfo => _t(
        en: 'PRIMARY FIELD INFORMATION',
        hi: 'प्राथमिक खेत जानकारी',
        mr: 'प्राथमिक शेत माहिती',
        kn: 'ಪ್ರಾಥಮಿಕ ಹೊಲದ ಮಾಹಿತಿ',
        ta: 'முதன்மை வயல் தகவல்',
        te: 'ప్రాథమిక పొలం సమాచారం',
        or: 'ପ୍ରାଥମିକ କ୍ଷେତ ସୂଚନା',
      );

  String get cropType => _t(
        en: 'Crop Type',
        hi: 'फसल का प्रकार',
        mr: 'पिकाचा प्रकार',
        kn: 'ಬೆಳೆ ಪ್ರಕಾರ',
        ta: 'பயிர் வகை',
        te: 'పంట రకం',
        or: 'ଫସଲ ପ୍ରକାର',
      );

  String get cropTypeHint => _t(
        en: 'Type to search crops...',
        hi: 'फसल खोजने के लिए लिखें...',
        mr: 'पिके शोधण्यासाठी टाइप करा...',
        kn: 'ಬೆಳೆಗಳನ್ನು ಹುಡುಕಿ...',
        ta: 'பயிர்களைத் தேட தட்டச்சு செய்யவும்...',
        te: 'పంటలను వెతకడానికి టైప్ చేయండి...',
        or: 'ଫସଲ ଖୋଜିବାକୁ ଟାଇପ୍ କରନ୍ତୁ...',
      );

  String get cropVariety => _t(
        en: 'Crop Variety',
        hi: 'फसल की किस्म',
        mr: 'पिकाची जात',
        kn: 'ಬೆಳೆ ತಳಿ',
        ta: 'பயிர் இனம்',
        te: 'పంట రకం / వెరైటీ',
        or: 'ଫସଲ ଜାତ',
      );

  String get cropVarietyHint => _t(
        en: 'Type to search variety...',
        hi: 'किस्म खोजने के लिए लिखें...',
        mr: 'जात शोधण्यासाठी टाइप करा...',
        kn: 'ತಳಿಯನ್ನು ಹುಡುಕಿ...',
        ta: 'வகையைத் தேட தட்டச்சு செய்யவும்...',
        te: 'వెరైటీని వెతకడానికి టైప్ చేయండి...',
        or: 'ଜାତ ଖୋଜିବାକୁ ଟାଇପ୍ କରନ୍ତୁ...',
      );

  String get plantationDate => _t(
        en: 'Plantation Date',
        hi: 'रोपण तिथि',
        mr: 'लागवडीची तारीख',
        kn: 'ನೆಡುವ ದಿನಾಂಕ',
        ta: 'நடவு தேதி',
        te: 'నాటు తేదీ',
        or: 'ରୋପଣ ତାରିଖ',
      );

  String get soilType => _t(
        en: 'SOIL TYPE',
        hi: 'मिट्टी का प्रकार',
        mr: 'मातीचा प्रकार',
        kn: 'ಮಣ್ಣಿನ ಪ್ರಕಾರ',
        ta: 'மண் வகை',
        te: 'నేల రకం',
        or: 'ମାଟି ପ୍ରକାର',
      );

  String get register => _t(
        en: 'Register',
        hi: 'पंजीकरण करें',
        mr: 'नोंदणी करा',
        kn: 'ನೋಂದಾಯಿಸಿ',
        ta: 'பதிவு செய்யவும்',
        te: 'నమోదు చేయండి',
        or: 'ପଞ୍ଜୀକରଣ କରନ୍ତୁ',
      );

  String get required => _t(
        en: 'Required',
        hi: 'आवश्यक',
        mr: 'आवश्यक',
        kn: 'ಅಗತ್ಯವಿದೆ',
        ta: 'தேவை',
        te: 'అవసరం',
        or: 'ଆବଶ୍ୟକ',
      );

  String get invalidEmail => _t(
        en: 'Invalid email',
        hi: 'अमान्य ईमेल',
        mr: 'अवैध ईमेल',
        kn: 'ಅಮಾನ್ಯ ಇಮೇಲ್',
        ta: 'தவறான மின்னஞ்சல்',
        te: 'చెల్లని ఇమెయిల్',
        or: 'ଅବୈଧ ଇମେଲ୍',
      );

  String get minPassword => _t(
        en: 'Min 6 characters',
        hi: 'कम से कम 6 अक्षर',
        mr: 'किमान ६ अक्षरे',
        kn: 'ಕನಿಷ್ಠ 6 ಅಕ್ಷರಗಳು',
        ta: 'குறைந்தது 6 எழுத்துகள்',
        te: 'కనీసం 6 అక్షరాలు',
        or: 'ସର୍ବନିମ୍ନ ୬ ଅକ୍ଷର',
      );

  String get confirmPasswordRequired => _t(
        en: 'Please confirm your password',
        hi: 'कृपया पासवर्ड की पुष्टि करें',
        mr: 'कृपया पासवर्डची पुष्टी करा',
        kn: 'ದಯವಿಟ್ಟು ಪಾಸ್‌ವರ್ಡ್ ದೃಢೀಕರಿಸಿ',
        ta: 'உங்கள் கடவுச்சொல்லை உறுதிப்படுத்தவும்',
        te: 'దయచేసి మీ పాస్‌వర్డ్‌ను నిర్ధారించండి',
        or: 'ଦୟାକରି ଆପଣଙ୍କ ପାସୱାର୍ଡ ନିଶ୍ଚିତ କରନ୍ତୁ',
      );

  String get passwordsDoNotMatch => _t(
        en: 'Passwords do not match.',
        hi: 'पासवर्ड मेल नहीं खाते।',
        mr: 'पासवर्ड जुळत नाहीत.',
        kn: 'ಪಾಸ್‌ವರ್ಡ್‌ಗಳು ಹೊಂದಿಕೆಯಾಗುತ್ತಿಲ್ಲ.',
        ta: 'கடவுச்சொற்கள் பொருந்தவில்லை.',
        te: 'పాస్‌వర్డ్‌లు సరిపోలడం లేదు.',
        or: 'ପାସୱାର୍ଡ ମେଳ ଖାଉନାହିଁ।',
      );

  String sandSiltClay(int sand, int silt, int clay) => _t(
        en: 'Sand $sand%  ·  Silt $silt%  ·  Clay $clay%',
        hi: 'रेत $sand%  ·  गाद $silt%  ·  मिट्टी $clay%',
        mr: 'वाळू $sand%  ·  गाळ $silt%  ·  चिकणमाती $clay%',
        kn: 'ಮರಳು $sand%  ·  ಹೂಳು $silt%  ·  ಜೇಡಿಮಣ್ಣು $clay%',
        ta: 'மணல் $sand%  ·  வண்டல் $silt%  ·  களிமண் $clay%',
        te: 'ఇసుక $sand%  ·  ఒండ్రు $silt%  ·  బంకమట్టి $clay%',
        or: 'ବାଲି $sand%  ·  ପଙ୍କ $silt%  ·  ମାଟି $clay%',
      );
}

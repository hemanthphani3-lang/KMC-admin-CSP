import 'package:flutter/material.dart';

class AppStrings {
  AppStrings(this.locale);

  final Locale locale;
  bool get isTelugu => locale.languageCode == 'te';

  String get appTitle => isTelugu ? 'క్లీన్ కాకినాడ' : 'Klean Kakinada';
  String get onboardingSubtitle => isTelugu
      ? 'కాకినాడ పౌర పారిశుధ్య ఫిర్యాదుల వేదిక (ప్రయోగాత్మక నిర్మాణం)'
      : 'Civic Sanitation & Waste Reporting Platform (Pilot Build)';
  String get getStarted => isTelugu ? 'ప్రారంభించండి' : 'Get Started';
  String get login => isTelugu ? 'లాగిన్' : 'Sign In';
  String get register => isTelugu ? 'నమోదు చేసుకోండి' : 'Create Citizen Account';
  String get email => isTelugu ? 'ఇమెయిల్' : 'Email Address';
  String get password => isTelugu ? 'పాస్‌వర్డ్' : 'Password';
  String get fullName => isTelugu ? 'పూర్తి పేరు' : 'Full Name';
  String get forgotPassword => isTelugu ? 'పాస్‌వర్డ్ మర్చిపోయారా?' : 'Forgot password?';
  String get verifyEmailTitle => isTelugu ? 'ఇమెయిల్ నిర్ధారణ అవసరం' : 'Verify Your Email';
  String get verifyEmailBody => isTelugu
      ? 'ఫిర్యాదులు సమర్పించే ముందు దయచేసి మీ ఇమెయిల్‌లోని లింక్ ద్వారా ఖాతాను నిర్ధారించండి.'
      : 'Please confirm your email link before logging in or submitting waste reports.';
  String get resendVerification => isTelugu ? 'ధృవీకరణ ఇమెయిల్ మళ్లీ పంపండి' : 'Resend Verification Email';
  String get reportWaste => isTelugu ? 'చెత్త ఫిర్యాదు చేయండి' : 'Report Waste';
  String get myReports => isTelugu ? 'నా ఫిర్యాదులు' : 'My Reports';
  String get nearbyApproved => isTelugu ? 'సమీప ఆమోదిత సమాచారం' : 'Nearby Approved Info';
  String get notifications => isTelugu ? 'సూచనలు' : 'Notifications';
  String get profile => isTelugu ? 'ప్రొఫైల్' : 'Profile';
  String get privacySettings => isTelugu ? 'గోప్యతా సెట్టింగ్‌లు' : 'Privacy Settings';
  String get draftRecovered => isTelugu
      ? 'అసంపూర్తిగా ఉన్న ఆఫ్‌లైన్ ఫిర్యాదు డ్రాఫ్ట్ పునరుద్ధరించబడింది.'
      : 'Saved offline draft available to resume or submit.';
  String get submitReport => isTelugu ? 'ఫిర్యాదు సమర్పించండి' : 'Submit Report';
  String get saveDraft => isTelugu ? 'డ్రాఫ్ట్ సేవ్ చేయండి' : 'Save Offline Draft';
  String get captureGps => isTelugu ? 'GPS స్థానం పొందండి' : 'Capture GPS Location';
  String get adjustPinManually => isTelugu ? 'పిన్ మాన్యువల్‌గా మార్చండి' : 'Adjust Location Pin';
  String get suspendedBanner => isTelugu
      ? 'మీ ఖాతా తాత్కాలికంగా నిలిపివేయబడింది. కొత్త ఫిర్యాదులు సమర్పించలేరు.'
      : 'Your account is suspended. Submitting new reports is disabled.';

  String statusLabel(String status) {
    if (!isTelugu) {
      return status.replaceAll('_', ' ').toUpperCase();
    }
    const teMap = {
      'submitted': 'సమర్పించబడింది',
      'under_review': 'పరిశీలనలో ఉంది',
      'verified': 'ధృవీకరించబడింది',
      'rejected': 'తిరస్కరించబడింది',
      'duplicate': 'నకిలీ ఫిర్యాదు',
      'assigned': 'సిబ్బందికి కేటాయించబడింది',
      'in_progress': 'పని జరుగుతోంది',
      'cleanup_submitted': 'శుభ్రత సమర్పించబడింది',
      'awaiting_verification': 'తనిఖీ కోసం వేచి ఉంది',
      'rework_required': 'మళ్లీ పని అవసరం',
      'resolved': 'పరిష్కరించబడింది',
      'reopened': 'మళ్లీ తెరవబడింది',
    };
    return teMap[status] ?? status;
  }
}

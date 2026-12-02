import 'package:flutter/material.dart';

class StaffStrings {
  StaffStrings(this.locale);

  final Locale locale;
  bool get isTelugu => locale.languageCode == 'te';

  String get appTitle => isTelugu ? 'క్లీన్ కాకినాడ సిబ్బంది' : 'Klean Kakinada Staff';
  String get assignedTasks => isTelugu ? 'కేటాయించిన పనులు' : 'Assigned Tasks';
  String get pendingSync => isTelugu ? 'పెండింగ్ సింక్' : 'Pending Synchronization';
  String get verificationStatus => isTelugu ? 'తనిఖీ స్థితి' : 'Verification Status';
  String get taskHistory => isTelugu ? 'పనుల చరిత్ర' : 'Task History';
  String get notifications => isTelugu ? 'సూచనలు' : 'Notifications';
  String get profile => isTelugu ? 'ప్రొఫైల్' : 'Profile';
  String get startCleanup => isTelugu ? 'శుభ్రత ప్రారంభించండి' : 'Start Cleanup';
  String get submitCompletion => isTelugu ? 'పూర్తి నివేదిక పంపండి' : 'Submit Completion for Review';
  String get syncNow => isTelugu ? 'ఇప్పుడు సింక్ చేయండి' : 'Sync Now';
  String get staleWarning => isTelugu
      ? 'ఈ పని రద్దు చేయబడింది లేదా వేరే సిబ్బందికి మార్చబడింది.'
      : 'Assignment revoked or reassigned on server; offline action rejected.';
  String get logoutPendingWarning => isTelugu
      ? 'సింక్ కాని ఆఫ్‌లైన్ పనులు ఉన్నాయి. ముందుగా సింక్ చేయండి లేదా సురక్షిత స్థానిక క్యూను నిలుపుకోండి.'
      : 'Unsynced offline actions or evidence exist. Sync before signing out to avoid delays.';

  String statusLabel(String status) {
    if (!isTelugu) return status.replaceAll('_', ' ').toUpperCase();
    const map = {
      'active': 'క్రియాశీలం',
      'assigned': 'కేటాయించబడింది',
      'in_progress': 'పని జరుగుతోంది',
      'completed_pending_review': 'తనిఖీ కోసం వేచి ఉంది',
      'awaiting_verification': 'తనిఖీ కోసం వేచి ఉంది',
      'rework_required': 'మళ్లీ పని అవసరం',
      'verified_resolved': 'ధృవీకరించబడింది',
      'revoked': 'రద్దు చేయబడింది',
      'reassigned': 'వేరే సిబ్బందికి మార్చబడింది',
    };
    return map[status] ?? status;
  }
}

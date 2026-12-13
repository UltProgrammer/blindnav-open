import 'package:flutter_test/flutter_test.dart';
import 'package:blindnav_open/models.dart';
import 'package:blindnav_open/services/assignment_service.dart';
import 'package:blindnav_open/services/telemetry_service.dart';
import 'package:blindnav_open/services/session_service.dart';

void main() {
  test('voice PIN words normalize and enforce 4–6 digits', () {
    expect(normalizeVoicePin('two four six eight'),'2468');
    expect(validVoicePin('one three five seven nine'),isTrue);
    expect(validVoicePin('one two three'),isFalse);
    expect(validVoicePin('one two three four five six seven'),isFalse);
  });
  test('seven day session expires at 168 hours', () {
    final at=DateTime.utc(2026,1,1);
    expect(sessionIsValid(at,at.add(const Duration(hours:167))),isTrue);
    expect(sessionIsValid(at,at.add(const Duration(hours:168))),isFalse);
    expect(sessionIsValid(at.add(const Duration(minutes:1)),at),isFalse);
  });
  test('guide can see only assigned visually impaired users', () {
    const people=[AppUser(id:'a',name:'A',role:UserRole.visuallyImpaired),AppUser(id:'b',name:'B',role:UserRole.visuallyImpaired),AppUser(id:'g',name:'G',role:UserRole.guide)];
    final links=AssignmentService({'a':{'g1','g2'},'b':{'g2'}});
    expect(links.usersVisibleToGuide('g1',people).map((e)=>e.id),['a']);
    expect(links.canCommunicate('b','g1'),isFalse);
  });
  test('telemetry JSON parses and fused distance chooses nearest valid reading', () {
    final service=TelemetryService(); final result=service.parse('{"lat":30.1,"lon":31.2,"nearest_cm":42,"objects":[{"label":"person","distance_cm":42,"direction":"ahead","confidence":0.9}]}');
    expect(result.objects.single.label,'person'); expect(result.lat,30.1);
    expect(service.nearestDistance(100,35),35); expect(service.nearestDistance(-1,20),20);
    expect(isValidCommand('SOS'),isTrue); expect(isValidCommand('REBOOT'),isFalse);
  });
}

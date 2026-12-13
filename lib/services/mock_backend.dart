import '../models.dart';
import 'assignment_service.dart';
import 'telemetry_service.dart';

class MockBackend {
  static const users = [
    AppUser(
        id: 'user-amina',
        name: 'Amina Hassan',
        role: UserRole.visuallyImpaired),
    AppUser(
        id: 'user-youssef',
        name: 'Youssef Ali',
        role: UserRole.visuallyImpaired,
        status: 'Walking'),
    AppUser(id: 'guide-nour', name: 'Nour Khaled', role: UserRole.guide),
    AppUser(id: 'guide-samir', name: 'Samir Adel', role: UserRole.guide),
  ];
  static final assignments = AssignmentService({
    'user-amina': {'guide-nour', 'guide-samir'},
    'user-youssef': {'guide-nour'}
  });
  static final commands = <RemoteCommandRequest>[];
  static const pins = {'amina': '2468', 'youssef': '13579'};
  static bool authenticate(String account, String pin) =>
      pins[account.toLowerCase()] == pin;
  static RemoteCommandRequest sendCommand(
      {required String userId,
      required String guideId,
      required String senderId,
      required String command}) {
    if (!isValidCommand(command) ||
        !assignments.canCommunicate(userId, guideId) ||
        senderId != guideId) {
      throw Exception('This guide is not assigned to the selected person.');
    }
    final request = RemoteCommandRequest(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        userId: userId,
        guideId: guideId,
        senderId: senderId,
        command: command);
    commands.add(request);
    return request;
  }

  static List<RemoteCommandRequest> pendingCommands(String userId) =>
      commands.where((c) => c.userId == userId && !c.handled).toList();
  static const sample = Telemetry(
      lat: 30.0444,
      lon: 31.2357,
      nearestCm: 74,
      battery: 86,
      objects: [
        DetectedObject('Person', 74, 'ahead', .94),
        DetectedObject('Curb', 128, 'right', .89),
        DetectedObject('Bicycle', 310, 'left', .81)
      ]);
}

enum UserRole { visuallyImpaired, guide }

class AppUser {
  const AppUser(
      {required this.id,
      required this.name,
      required this.role,
      this.status = 'Online'});
  final String id, name, status;
  final UserRole role;
}

class DetectedObject {
  const DetectedObject(
      this.label, this.distanceCm, this.direction, this.confidence);
  final String label, direction;
  final double distanceCm, confidence;
  factory DetectedObject.fromJson(Map<String, dynamic> j) => DetectedObject(
      '${j['label'] ?? 'Unknown'}',
      (j['distance_cm'] as num? ?? 0).toDouble(),
      '${j['direction'] ?? 'ahead'}',
      (j['confidence'] as num? ?? 0).toDouble());
}

class Telemetry {
  const Telemetry(
      {required this.lat,
      required this.lon,
      required this.nearestCm,
      required this.objects,
      this.fall = false,
      this.shout = false,
      this.sos = false,
      this.battery = 86});
  final double lat, lon, nearestCm, battery;
  final List<DetectedObject> objects;
  final bool fall, shout, sos;
  factory Telemetry.fromJson(Map<String, dynamic> j) => Telemetry(
      lat: (j['lat'] as num? ?? 30.0444).toDouble(),
      lon: (j['lon'] as num? ?? 31.2357).toDouble(),
      nearestCm: (j['nearest_cm'] as num? ?? 142).toDouble(),
      objects: ((j['objects'] as List?) ?? [])
          .map((e) => DetectedObject.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      fall: j['fall'] == true,
      shout: j['shout'] == true,
      sos: j['sos'] == true,
      battery: (j['battery'] as num? ?? 86).toDouble());
}

class MessageItem {
  MessageItem(this.from, this.text, {this.urgent = false, DateTime? at})
      : at = at ?? DateTime.now();
  final String from, text;
  final bool urgent;
  final DateTime at;
}

class RemoteCommandRequest {
  RemoteCommandRequest(
      {required this.id,
      required this.userId,
      required this.guideId,
      required this.command,
      required this.senderId,
      DateTime? at})
      : at = at ?? DateTime.now();
  final String id, userId, guideId, command, senderId;
  final DateTime at;
  bool handled = false;
  String? response;
}

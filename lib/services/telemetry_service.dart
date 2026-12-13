import 'dart:convert';
import '../models.dart';

class TelemetryService {
  Telemetry parse(String json) =>
      Telemetry.fromJson(Map<String, dynamic>.from(jsonDecode(json) as Map));
  double nearestDistance(double ultrasonicCm, double irCm) =>
      [ultrasonicCm, irCm]
          .where((d) => d > 0 && d.isFinite)
          .fold<double>(double.infinity, (a, b) => a < b ? a : b);
}

bool isValidCommand(String command) =>
    const {'CANCEL', 'SOS', 'LOC', 'STATUS'}.contains(command);

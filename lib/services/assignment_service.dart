import '../models.dart';

class AssignmentService {
  AssignmentService(this.links);

  /// userId -> guide IDs. Backend must enforce the same relationship in policies.
  final Map<String, Set<String>> links;
  List<AppUser> usersVisibleToGuide(String guideId, Iterable<AppUser> users) =>
      users
          .where((u) =>
              u.role == UserRole.visuallyImpaired &&
              (links[u.id]?.contains(guideId) ?? false))
          .toList();
  List<String> guidesForUser(String userId) =>
      (links[userId] ?? const {}).toList();
  bool canCommunicate(String userId, String guideId) =>
      links[userId]?.contains(guideId) ?? false;
  void assign(String userId, String guideId, {bool primary = false}) {
    final set = links.putIfAbsent(userId, () => <String>{});
    if (set.contains(guideId)) return;
    if (primary && set.isNotEmpty) {
      final rest = set.toList();
      set
        ..clear()
        ..add(guideId)
        ..addAll(rest);
    } else {
      set.add(guideId);
    }
  }
}

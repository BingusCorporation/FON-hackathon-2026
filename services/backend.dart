import 'package:mentorstvo_desktop/models.dart';

abstract class Backend {
  Future<AppUser?> restoreSession();

  Future<AppUser> signIn(String email, String password);

  Future<AppUser> signUp({
    required String name,
    required String email,
    required String password,
    required Role role,
  });

  Future<void> signOut();

  // Projects (Google Classroom courses)
  Stream<List<Project>> watchProjects(AppUser user);

  Future<Project> createProject({
    required String title,
    required String description,
    required AppUser mentor,
    String? bannerImageUrl,
    List<DriveAttachment> resources = const [],
  });

  Future<void> deleteProject({
    required Project project,
    required AppUser mentor,
  });

  Future<void> updateProjectResources({
    required String projectId,
    String? bannerImageUrl,
    required List<DriveAttachment> resources,
  });

  Future<void> updateProjectMeetUrl({
    required String projectId,
    required String meetUrl,
  });

  Future<Project> joinProjectByCode({
    required String code,
    required AppUser student,
  });

  // General Project Stream (Announcements, Materials, Homework Feed)
  Stream<List<ProjectStreamPost>> watchProjectStream(String projectId);

  Future<void> createStreamPost({
    required String projectId,
    required StreamPostType type,
    required AppUser author,
    required String title,
    required String body,
    List<DriveAttachment> attachments = const [],
  });

  Future<void> deleteStreamPost(String projectId, String postId);

  // People & Class Rankings
  Future<List<AppUser>> getProjectMembers(Project project);

  Future<List<AppUser>> getProjectParticipants(Project project);

  Stream<List<DirectConversation>> watchDirectConversations({
    required String projectId,
    required String userId,
  });

  Future<DirectConversation> openDirectConversation({
    required Project project,
    required AppUser currentUser,
    required AppUser otherUser,
  });

  Stream<List<DirectMessage>> watchDirectMessages({
    required String projectId,
    required String conversationId,
  });

  Future<void> sendDirectMessage({
    required String projectId,
    required String conversationId,
    required AppUser sender,
    required String text,
  });

  Future<List<StudentRankEntry>> getProjectLeaderboard(Project project);

  // Homeworks inside a project
  Stream<List<Homework>> watchHomeworks(String projectId);

  Future<void> createHomework({
    required String projectId,
    required AppUser mentor,
    required String title,
    required String description,
    DateTime? dueDate,
    List<DriveAttachment> attachments = const [],
  });

  Future<void> deleteHomework(String projectId, String homeworkId);

  // Submissions & Snapshots
  Future<void> startSubmission(
    String projectId,
    String homeworkId,
    AppUser student,
  );

  Future<void> markSubmitted(
    String projectId,
    String homeworkId,
    String studentId,
  );

  Future<void> saveSnapshot(
    String projectId,
    String homeworkId,
    String studentId,
    Map<String, dynamic> snapshot,
  );

  Stream<List<Submission>> watchSubmissions(
    String projectId,
    String homeworkId,
  );

  Stream<Submission?> watchMySubmission(
    String projectId,
    String homeworkId,
    String studentId,
  );

  Future<List<CodeSnapshot>> getSnapshots(
    String projectId,
    String homeworkId,
    String studentId,
  );
  Future<void> setLiveShareRequest({
    required String projectId,
    required String homeworkId,
    required String homeworkTitle,
    required AppUser student,
    required String liveShareUrl,
  });

  Future<void> clearLiveShareRequest(String projectId, String studentId);

  Stream<List<LiveShareRequest>> watchLiveShareRequests(String projectId);
  Future<void> saveMentorReview({
    required String projectId,
    required String homeworkId,
    required String studentId,
    String? grade,
    String? mentorComment,
    String? aiReview,
  });
}

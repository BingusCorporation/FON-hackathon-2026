enum Role { mentor, student }

DateTime _asDate(Object? v) {
  if (v is DateTime) return v;
  return DateTime.tryParse('$v') ?? DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? _asNullableDate(Object? v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  return DateTime.tryParse('$v');
}

List<String> _asStringList(Object? v) {
  if (v is List) return v.map((e) => '$e').toList();
  return const [];
}

List<DriveAttachment> _asAttachments(Object? v) {
  if (v is List) {
    return v
        .whereType()
        .map((m) => DriveAttachment.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }
  return const [];
}

class DriveAttachment {
  DriveAttachment({
    required this.name,
    required this.url,
    this.driveFileId,
    this.mimeType = 'application/octet-stream',
    this.sizeBytes,
  });

  final String name;
  final String url;
  final String? driveFileId;
  final String mimeType;
  final int? sizeBytes;

  bool get isImage =>
      mimeType.startsWith('image/') ||
      RegExp(r'\.(png|jpe?g|gif|webp)$', caseSensitive: false).hasMatch(name);

  String? get directImageUrl {
    if (driveFileId != null && driveFileId!.isNotEmpty && isImage) {
      return 'https://drive.google.com/uc?export=view&id=$driveFileId';
    }
    if (isImage) return url;
    return null;
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'url': url,
    if (driveFileId != null) 'driveFileId': driveFileId,
    'mimeType': mimeType,
    if (sizeBytes != null) 'sizeBytes': sizeBytes,
  };

  factory DriveAttachment.fromMap(Map<String, dynamic> m) => DriveAttachment(
    name: (m['name'] ?? 'Attachment') as String,
    url: (m['url'] ?? '') as String,
    driveFileId: m['driveFileId'] as String?,
    mimeType: (m['mimeType'] ?? 'application/octet-stream') as String,
    sizeBytes: (m['sizeBytes'] as num?)?.toInt(),
  );
}

class AppUser {
  AppUser({
    required this.uid,
    required this.email,
    required this.name,
    required this.role,
    this.projectIds = const [],
  });

  final String uid;
  final String email;
  final String name;
  final Role role;
  final List<String> projectIds;

  bool get isMentor => role == Role.mentor;

  AppUser copyWith({List<String>? projectIds}) => AppUser(
    uid: uid,
    email: email,
    name: name,
    role: role,
    projectIds: projectIds ?? this.projectIds,
  );

  factory AppUser.fromMap(String uid, Map<String, dynamic> m) => AppUser(
    uid: uid,
    email: (m['email'] ?? '') as String,
    name: (m['name'] ?? '') as String,
    role: m['role'] == 'mentor' ? Role.mentor : Role.student,
    projectIds: _asStringList(m['projectIds']),
  );
}

class Project {
  Project({
    required this.id,
    required this.title,
    required this.description,
    required this.joinCode,
    required this.mentorId,
    required this.mentorName,
    required this.memberIds,
    required this.createdAt,
    this.bannerImageUrl,
    this.resources = const [],
    this.meetUrl = '',
  });

  final String id;
  final String title;
  final String description;
  final String joinCode;
  final String mentorId;
  final String mentorName;
  final List<String> memberIds;
  final DateTime createdAt;
  final String? bannerImageUrl;
  final List<DriveAttachment> resources;
  final String meetUrl;

  Project copyWith({String? meetUrl}) => Project(
    id: id,
    title: title,
    description: description,
    joinCode: joinCode,
    mentorId: mentorId,
    mentorName: mentorName,
    memberIds: memberIds,
    createdAt: createdAt,
    bannerImageUrl: bannerImageUrl,
    resources: resources,
    meetUrl: meetUrl ?? this.meetUrl,
  );

  factory Project.fromMap(String id, Map<String, dynamic> m) => Project(
    id: id,
    title: (m['title'] ?? '') as String,
    description: (m['description'] ?? '') as String,
    joinCode: (m['joinCode'] ?? '') as String,
    mentorId: (m['mentorId'] ?? '') as String,
    mentorName: (m['mentorName'] ?? 'Mentor') as String,
    memberIds: _asStringList(m['memberIds']),
    createdAt: _asDate(m['createdAt']),
    bannerImageUrl: m['bannerImageUrl'] as String?,
    resources: _asAttachments(m['resources']),
    meetUrl: (m['meetUrl'] ?? '') as String,
  );
}

enum StreamPostType { announcement, material, homework }

class ProjectStreamPost {
  ProjectStreamPost({
    required this.id,
    required this.type,
    required this.authorId,
    required this.authorName,
    required this.title,
    required this.body,
    required this.attachments,
    required this.createdAt,
  });

  final String id;
  final StreamPostType type;
  final String authorId;
  final String authorName;
  final String title;
  final String body;
  final List<DriveAttachment> attachments;
  final DateTime createdAt;

  factory ProjectStreamPost.fromMap(String id, Map<String, dynamic> m) {
    final rawType = (m['type'] ?? 'announcement') as String;
    final type = StreamPostType.values.firstWhere(
      (e) => e.name == rawType,
      orElse: () => StreamPostType.announcement,
    );
    return ProjectStreamPost(
      id: id,
      type: type,
      authorId: (m['authorId'] ?? '') as String,
      authorName: (m['authorName'] ?? 'Mentor') as String,
      title: (m['title'] ?? '') as String,
      body: (m['body'] ?? '') as String,
      attachments: _asAttachments(m['attachments']),
      createdAt: _asDate(m['createdAt']),
    );
  }
}

class DirectConversation {
  const DirectConversation({
    required this.id,
    required this.participantIds,
    required this.participantNames,
    required this.lastMessage,
    required this.lastSenderId,
    required this.updatedAt,
  });

  final String id;
  final List<String> participantIds;
  final Map<String, String> participantNames;
  final String lastMessage;
  final String lastSenderId;
  final DateTime updatedAt;

  String otherParticipantId(String currentUserId) =>
      participantIds.firstWhere((id) => id != currentUserId);

  String displayNameFor(String userId) =>
      participantNames[userId] ?? 'Project member';

  factory DirectConversation.fromMap(String id, Map<String, dynamic> map) {
    final rawNames = map['participantNames'];
    return DirectConversation(
      id: id,
      participantIds: _asStringList(map['participantIds']),
      participantNames: rawNames is Map
          ? rawNames.map((key, value) => MapEntry('$key', '$value'))
          : const {},
      lastMessage: (map['lastMessage'] ?? '') as String,
      lastSenderId: (map['lastSenderId'] ?? '') as String,
      updatedAt: _asDate(map['updatedAt']),
    );
  }
}

class DirectMessage {
  const DirectMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.createdAt,
  });

  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final DateTime createdAt;

  factory DirectMessage.fromMap(String id, Map<String, dynamic> map) =>
      DirectMessage(
        id: id,
        senderId: (map['senderId'] ?? '') as String,
        senderName: (map['senderName'] ?? 'Project member') as String,
        text: (map['text'] ?? '') as String,
        createdAt: _asDate(map['createdAt']),
      );
}

class Homework {
  Homework({
    required this.id,
    required this.projectId,
    required this.title,
    required this.description,
    required this.createdAt,
    this.dueDate,
    this.attachments = const [],
  });

  final String id;
  final String projectId;
  final String title;
  final String description;
  final DateTime createdAt;
  final DateTime? dueDate;
  final List<DriveAttachment> attachments;

  factory Homework.fromMap(
    String id,
    String projectId,
    Map<String, dynamic> m,
  ) => Homework(
    id: id,
    projectId: projectId,
    title: (m['title'] ?? '') as String,
    description: (m['description'] ?? '') as String,
    createdAt: _asDate(m['createdAt']),
    dueDate: _asNullableDate(m['dueDate']),
    attachments: _asAttachments(m['attachments']),
  );
}

class Submission {
  Submission({
    required this.studentId,
    required this.studentName,
    required this.status,
    required this.startedAt,
    this.lastSnapshotAt,
    this.snapshotCount = 0,
    this.grade,
    this.mentorComment,
    this.aiReview,
  });

  final String studentId;
  final String studentName;
  final String status;
  final DateTime startedAt;
  final DateTime? lastSnapshotAt;
  final int snapshotCount;
  final String? grade;
  final String? mentorComment;
  final String? aiReview;

  factory Submission.fromMap(String uid, Map<String, dynamic> m) => Submission(
    studentId: uid,
    studentName: (m['studentName'] ?? 'Student') as String,
    status: (m['status'] ?? 'working') as String,
    startedAt: _asDate(m['startedAt']),
    lastSnapshotAt: _asNullableDate(m['lastSnapshotAt']),
    snapshotCount: (m['snapshotCount'] as num?)?.toInt() ?? 0,
    grade: m['grade'] as String?,
    mentorComment: m['mentorComment'] as String?,
    aiReview: m['aiReview'] as String?,
  );
}

class LiveShareRequest {
  const LiveShareRequest({
    required this.studentId,
    required this.studentName,
    required this.projectId,
    required this.homeworkId,
    required this.homeworkTitle,
    required this.liveShareUrl,
    required this.createdAt,
  });

  final String studentId;
  final String studentName;
  final String projectId;
  final String homeworkId;
  final String homeworkTitle;
  final String liveShareUrl;
  final DateTime createdAt;

  factory LiveShareRequest.fromMap(String id, Map<String, dynamic> map) {
    final rawTime = map['createdAt'];
    DateTime ts = DateTime.now();
    if (rawTime is DateTime) {
      ts = rawTime;
    } else if (rawTime is String) {
      ts = DateTime.tryParse(rawTime) ?? DateTime.now();
    }

    return LiveShareRequest(
      studentId: (map['studentId'] as String?) ?? id,
      studentName: (map['studentName'] as String?) ?? 'Student',
      projectId: (map['projectId'] as String?) ?? '',
      homeworkId: (map['homeworkId'] as String?) ?? '',
      homeworkTitle: (map['homeworkTitle'] as String?) ?? '',
      liveShareUrl: (map['liveShareUrl'] as String?) ?? '',
      createdAt: ts,
    );
  }
}

class CodeSnapshot {
  CodeSnapshot({
    required this.n,
    required this.hash,
    required this.patch,
    required this.filesChanged,
    required this.exitCode,
    required this.truncated,
    required this.receivedAt,
  });

  final int n;
  final String hash;
  final String patch;
  final List<String> filesChanged;
  final int? exitCode;
  final bool truncated;
  final DateTime receivedAt;

  factory CodeSnapshot.fromMap(String id, Map<String, dynamic> m) =>
      CodeSnapshot(
        n: (m['n'] as num?)?.toInt() ?? int.tryParse(id) ?? 0,
        hash: (m['hash'] ?? '') as String,
        patch: (m['patch'] ?? '') as String,
        filesChanged: _asStringList(m['filesChanged']),
        exitCode: (m['exitCode'] as num?)?.toInt(),
        truncated: m['truncated'] == true,
        receivedAt: _asDate(m['receivedAt'] ?? m['ts']),
      );
}

class StudentRankEntry {
  StudentRankEntry({
    required this.user,
    required this.completedCount,
    required this.totalSnapshots,
    required this.averageScore,
  });

  final AppUser user;
  final int completedCount;
  final int totalSnapshots;
  final double? averageScore;
}

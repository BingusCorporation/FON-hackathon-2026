import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firedart/firedart.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/services/backend.dart';

class JsonFileStore extends TokenStore {
  JsonFileStore(this._file);
  final File _file;

  factory JsonFileStore.defaultLocation() {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return JsonFileStore(File('$home/.codementor_auth.json'));
  }

  @override
  void delete() {
    if (_file.existsSync()) _file.deleteSync();
  }

  @override
  Token? read() {
    if (!_file.existsSync()) return null;
    try {
      final map = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      return Token.fromMap(map);
    } catch (_) {
      return null;
    }
  }

  @override
  void write(Token? token) {
    if (token == null) {
      delete();
      return;
    }
    _file.writeAsStringSync(jsonEncode(token.toMap()));
    if (!Platform.isWindows) {
      Process.runSync('chmod', ['600', _file.path]);
    }
  }
}

class FiredartBackend implements Backend {
  FiredartBackend({required String apiKey, required String projectId}) {
    FirebaseAuth.initialize(apiKey, JsonFileStore.defaultLocation());
    Firestore.initialize(projectId);
  }

  CollectionReference get _users => Firestore.instance.collection('users');
  CollectionReference get _projects =>
      Firestore.instance.collection('projects');
  CollectionReference get _joinCodes =>
      Firestore.instance.collection('joinCodes');

  CollectionReference _streamPosts(String pid) =>
      _projects.document(pid).collection('stream');

  CollectionReference _homeworks(String pid) =>
      _projects.document(pid).collection('homeworks');

  CollectionReference _conversations(String pid) =>
      _projects.document(pid).collection('conversations');

  CollectionReference _messages(String pid, String conversationId) =>
      _conversations(pid).document(conversationId).collection('messages');

  CollectionReference _submissions(String pid, String hid) =>
      _homeworks(pid).document(hid).collection('submissions');

  DocumentReference _submission(String pid, String hid, String uid) =>
      _submissions(pid, hid).document(uid);

  // In-memory profile cache so repeated leaderboard refreshes don't re-fetch user docs
  final Map<String, AppUser> _userCache = {};
  final Map<String, int> _snapshotCounts = {};

  Future<AppUser> _loadProfile(String uid, {bool forceRefresh = false}) async {
    if (!forceRefresh && _userCache.containsKey(uid)) {
      return _userCache[uid]!;
    }
    final doc = await _users.document(uid).get();
    final user = AppUser.fromMap(uid, doc.map);
    _userCache[uid] = user;
    return user;
  }

  /// Lifecycle-aware broadcast poller:
  /// - Starts fetching only when at least 1 listener subscribes.
  /// - Cancels the timer immediately when all listeners unsubscribe (e.g., tab switch or screen pop).
  /// - Prevents overlapping network requests if a query takes longer than [interval].
  Stream<T> _poll<T>(
    Future<T> Function() fetch, {
    Duration interval = const Duration(seconds: 8),
  }) {
    late StreamController<T> controller;
    Timer? timer;
    var inFlight = false;

    Future<void> runFetch() async {
      if (inFlight ||
          controller.isClosed ||
          !FirebaseAuth.instance.isSignedIn) {
        return;
      }
      inFlight = true;
      try {
        final data = await fetch();
        if (!controller.isClosed) {
          controller.add(data);
        }
      } catch (e, st) {
        if (!controller.isClosed) {
          controller.addError(e, st);
        }
      } finally {
        inFlight = false;
      }
    }

    controller = StreamController<T>.broadcast(
      onListen: () {
        runFetch();
        timer?.cancel();
        timer = Timer.periodic(interval, (_) => runFetch());
      },
      onCancel: () {
        timer?.cancel();
        timer = null;
      },
    );

    return controller.stream;
  }

  @override
  Future<AppUser?> restoreSession() async {
    final auth = FirebaseAuth.instance;
    if (!auth.isSignedIn) return null;
    try {
      final user = await auth.getUser();
      return await _loadProfile(user.id, forceRefresh: true);
    } catch (_) {
      auth.signOut();
      return null;
    }
  }

  @override
  Future<AppUser> signIn(String email, String password) async {
    final user = await FirebaseAuth.instance.signIn(email, password);
    return _loadProfile(user.id, forceRefresh: true);
  }

  @override
  Future<AppUser> signUp({
    required String name,
    required String email,
    required String password,
    required Role role,
  }) async {
    final user = await FirebaseAuth.instance.signUp(email, password);
    await _users.document(user.id).set({
      'name': name,
      'email': email,
      'role': role.name,
      'projectIds': <String>[],
    });
    final profile = AppUser(
      uid: user.id,
      email: email,
      name: name,
      role: role,
      projectIds: const [],
    );
    _userCache[user.id] = profile;
    return profile;
  }

  @override
  Future<void> signOut() async {
    _userCache.clear();
    FirebaseAuth.instance.signOut();
  }

  @override
  Stream<List<Project>> watchProjects(AppUser user) => _poll(() async {
    // Run server-side filtered queries in parallel instead of downloading the whole collection
    final results = await Future.wait([
      _projects.where('mentorId', isEqualTo: user.uid).get(),
      _projects.where('memberIds', arrayContains: user.uid).get(),
    ]);

    final byId = <String, Project>{};
    for (final docs in results) {
      for (final d in docs) {
        byId[d.id] = Project.fromMap(d.id, d.map);
      }
    }

    return byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }, interval: const Duration(seconds: 10));

  @override
  Future<Project> createProject({
    required String title,
    required String description,
    required AppUser mentor,
    String? bannerImageUrl,
    List<DriveAttachment> resources = const [],
  }) async {
    final code = await _allocateJoinCode();
    final now = DateTime.now();
    final doc = await _projects.add({
      'title': title,
      'description': description,
      'joinCode': code,
      'mentorId': mentor.uid,
      'mentorName': mentor.name,
      'memberIds': <String>[],
      if (bannerImageUrl != null && bannerImageUrl.isNotEmpty)
        'bannerImageUrl': bannerImageUrl,
      'resources': resources.map((r) => r.toMap()).toList(),
      'createdAt': now,
    });

    await _joinCodes.document(code).set({'projectId': doc.id});

    final updatedIds = {...mentor.projectIds, doc.id}.toList();
    await _users.document(mentor.uid).update({'projectIds': updatedIds});

    return Project(
      id: doc.id,
      title: title,
      description: description,
      joinCode: code,
      mentorId: mentor.uid,
      mentorName: mentor.name,
      memberIds: const [],
      createdAt: now,
      bannerImageUrl: bannerImageUrl,
      resources: resources,
    );
  }

  @override
  Future<void> updateProjectResources({
    required String projectId,
    String? bannerImageUrl,
    required List<DriveAttachment> resources,
  }) async {
    await _projects.document(projectId).update({
      if (bannerImageUrl != null) 'bannerImageUrl': bannerImageUrl,
      'resources': resources.map((r) => r.toMap()).toList(),
    });
  }

  @override
  Future<void> updateProjectMeetUrl({
    required String projectId,
    required String meetUrl,
  }) async {
    await _projects.document(projectId).update({'meetUrl': meetUrl});
  }

  Future<void> _deleteCollectionDocuments(
    CollectionReference collection,
  ) async {
    for (final document in await _getAllDocuments(collection)) {
      await collection.document(document.id).delete();
    }
  }

  Future<List<Document>> _getAllDocuments(
    CollectionReference collection,
  ) async {
    final documents = <Document>[];
    var nextPageToken = '';
    do {
      final page = await collection.get(nextPageToken: nextPageToken);
      documents.addAll(page);
      nextPageToken = page.nextPageToken;
    } while (nextPageToken.isNotEmpty);
    return documents;
  }

  Future<void> _deleteHomeworkSubcollections(
    String projectId,
    String homeworkId,
  ) async {
    final submissions = await _getAllDocuments(
      _submissions(projectId, homeworkId),
    );
    for (final submission in submissions) {
      final submissionRef = _submission(projectId, homeworkId, submission.id);
      await _deleteCollectionDocuments(submissionRef.collection('snapshots'));
      await submissionRef.delete();
    }
  }

  Future<void> _deleteProjectConversations(String projectId) async {
    final conversations = await _getAllDocuments(_conversations(projectId));
    for (final conversation in conversations) {
      final conversationRef = _conversations(
        projectId,
      ).document(conversation.id);
      await _deleteCollectionDocuments(conversationRef.collection('messages'));
      await conversationRef.delete();
    }
  }

  @override
  Future<void> deleteProject({
    required Project project,
    required AppUser mentor,
  }) async {
    final projectRef = _projects.document(project.id);
    if (!await projectRef.exists) return;

    final projectDoc = await projectRef.get();
    final currentProject = Project.fromMap(projectDoc.id, projectDoc.map);
    if (!mentor.isMentor || currentProject.mentorId != mentor.uid) {
      throw Exception('Only the project mentor can delete this project.');
    }

    await _deleteCollectionDocuments(_streamPosts(project.id));

    final homeworks = await _getAllDocuments(_homeworks(project.id));
    for (final homework in homeworks) {
      await _deleteHomeworkSubcollections(project.id, homework.id);
      await _homeworks(project.id).document(homework.id).delete();
    }

    await _deleteCollectionDocuments(
      projectRef.collection('liveShareRequests'),
    );
    await _deleteProjectConversations(project.id);

    if (currentProject.joinCode.isNotEmpty) {
      final codeRef = _joinCodes.document(currentProject.joinCode);
      if (await codeRef.exists) {
        final code = await codeRef.get();
        if (code.map['projectId'] == project.id) {
          await codeRef.delete();
        }
      }
    }

    final mentorRef = _users.document(mentor.uid);
    if (await mentorRef.exists) {
      final mentorDoc = await mentorRef.get();
      final projectIds = (mentorDoc.map['projectIds'] as List? ?? const [])
          .where((id) => id != project.id)
          .toList();
      await mentorRef.update({'projectIds': projectIds});
    }

    await projectRef.delete();
  }

  @override
  Future<Project> joinProjectByCode({
    required String code,
    required AppUser student,
  }) async {
    final normalized = code.trim().toUpperCase();
    if (normalized.isEmpty) {
      throw Exception('Please enter a project code.');
    }

    final codeRef = _joinCodes.document(normalized);
    if (!await codeRef.exists) {
      throw Exception('No project found with code "$normalized".');
    }

    final codeDoc = await codeRef.get();
    final projectId = codeDoc.map['projectId'] as String?;
    if (projectId == null || projectId.isEmpty) {
      throw Exception('Invalid project reference for code "$normalized".');
    }

    final projRef = _projects.document(projectId);
    if (!await projRef.exists) {
      throw Exception('This project no longer exists.');
    }

    final projDoc = await projRef.get();
    final project = Project.fromMap(projDoc.id, projDoc.map);

    if (project.mentorId == student.uid) {
      throw Exception('You are the mentor of this project.');
    }

    if (!project.memberIds.contains(student.uid)) {
      final updatedMembers = [...project.memberIds, student.uid];
      await projRef.update({'memberIds': updatedMembers});

      final updatedUserProjects = {...student.projectIds, projectId}.toList();
      await _users.document(student.uid).update({
        'projectIds': updatedUserProjects,
      });

      return Project(
        id: project.id,
        title: project.title,
        description: project.description,
        joinCode: project.joinCode,
        mentorId: project.mentorId,
        mentorName: project.mentorName,
        memberIds: updatedMembers,
        createdAt: project.createdAt,
        bannerImageUrl: project.bannerImageUrl,
        resources: project.resources,
        meetUrl: project.meetUrl,
      );
    }

    return project;
  }

  Future<String> _allocateJoinCode() async {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rand = Random.secure();
    for (var attempt = 0; attempt < 10; attempt++) {
      final code = List.generate(
        6,
        (_) => alphabet[rand.nextInt(alphabet.length)],
      ).join();
      if (!await _joinCodes.document(code).exists) {
        return code;
      }
    }
    throw Exception('Could not generate a unique join code. Try again.');
  }

  @override
  Stream<List<ProjectStreamPost>> watchProjectStream(String projectId) =>
      _poll(() async {
        final docs = await _streamPosts(projectId).get();
        return docs.map((d) => ProjectStreamPost.fromMap(d.id, d.map)).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      });

  @override
  Future<void> createStreamPost({
    required String projectId,
    required StreamPostType type,
    required AppUser author,
    required String title,
    required String body,
    List<DriveAttachment> attachments = const [],
  }) async {
    await _streamPosts(projectId).add({
      'type': type.name,
      'authorId': author.uid,
      'authorName': author.name,
      'title': title,
      'body': body,
      'attachments': attachments.map((a) => a.toMap()).toList(),
      'createdAt': DateTime.now(),
    });
  }

  @override
  Future<void> deleteStreamPost(String projectId, String postId) async {
    await _streamPosts(projectId).document(postId).delete();
  }

  @override
  Future<List<AppUser>> getProjectMembers(Project project) async {
    if (project.memberIds.isEmpty) return const [];

    // Fetch all missing student profiles in parallel instead of sequentially
    final futures = project.memberIds.map((uid) async {
      try {
        return await _loadProfile(uid);
      } catch (_) {
        return null;
      }
    });

    final resolved = await Future.wait(futures);
    final members = resolved.whereType<AppUser>().toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return members;
  }

  @override
  Future<List<AppUser>> getProjectParticipants(Project project) async {
    final members = await getProjectMembers(project);
    final mentor = await _loadProfile(project.mentorId);
    return [...members, mentor]..sort((a, b) => a.name.compareTo(b.name));
  }

  String _directConversationId(String firstUserId, String secondUserId) =>
      base64Url
          .encode(
            utf8.encode(([firstUserId, secondUserId]..sort()).join('\u0000')),
          )
          .replaceAll('=', '');

  @override
  Stream<List<DirectConversation>> watchDirectConversations({
    required String projectId,
    required String userId,
  }) => _poll(() async {
    final docs = await _conversations(
      projectId,
    ).where('participantIds', arrayContains: userId).get();
    return docs
        .map((doc) => DirectConversation.fromMap(doc.id, doc.map))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  });

  @override
  Future<DirectConversation> openDirectConversation({
    required Project project,
    required AppUser currentUser,
    required AppUser otherUser,
  }) async {
    if (currentUser.uid == otherUser.uid) {
      throw ArgumentError('You cannot start a conversation with yourself.');
    }

    final conversationId = _directConversationId(
      currentUser.uid,
      otherUser.uid,
    );
    final reference = _conversations(project.id).document(conversationId);
    if (!await reference.exists) {
      await reference.set({
        'participantIds': [currentUser.uid, otherUser.uid]..sort(),
        'participantNames': {
          currentUser.uid: currentUser.name,
          otherUser.uid: otherUser.name,
        },
        'lastMessage': '',
        'lastSenderId': '',
        'updatedAt': DateTime.now(),
      });
    }

    final conversation = await reference.get();
    return DirectConversation.fromMap(conversation.id, conversation.map);
  }

  @override
  Stream<List<DirectMessage>> watchDirectMessages({
    required String projectId,
    required String conversationId,
  }) => _poll(() async {
    final docs = await _messages(projectId, conversationId).get();
    return docs.map((doc) => DirectMessage.fromMap(doc.id, doc.map)).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  });

  @override
  Future<void> sendDirectMessage({
    required String projectId,
    required String conversationId,
    required AppUser sender,
    required String text,
  }) async {
    final trimmedText = text.trim();
    if (trimmedText.isEmpty) return;
    if (trimmedText.length > 4000) {
      throw ArgumentError('Messages must be 4,000 characters or fewer.');
    }

    final now = DateTime.now();
    await _messages(projectId, conversationId).add({
      'senderId': sender.uid,
      'senderName': sender.name,
      'text': trimmedText,
      'createdAt': now,
    });
    await _conversations(projectId).document(conversationId).update({
      'lastMessage': trimmedText,
      'lastSenderId': sender.uid,
      'updatedAt': now,
    });
  }

  @override
  Future<List<StudentRankEntry>> getProjectLeaderboard(Project project) async {
    if (project.memberIds.isEmpty) return const [];

    // Fetch members and homeworks concurrently
    final results = await Future.wait([
      getProjectMembers(project),
      _homeworks(project.id).get(),
    ]);

    final members = results[0] as List<AppUser>;
    final hwDocs = results[1] as List<Document>;

    // Fetch all homework submissions in parallel instead of sequentially
    final allSubLists = await Future.wait(
      hwDocs.map((hw) => _submissions(project.id, hw.id).get()),
    );

    final completed = <String, int>{};
    final snapshots = <String, int>{};
    final scores = <String, List<double>>{};

    for (final subDocs in allSubLists) {
      for (final subDoc in subDocs) {
        final sub = Submission.fromMap(subDoc.id, subDoc.map);
        if (sub.status == 'submitted') {
          completed[sub.studentId] = (completed[sub.studentId] ?? 0) + 1;
        }
        snapshots[sub.studentId] =
            (snapshots[sub.studentId] ?? 0) + sub.snapshotCount;

        final parsed = _parseNumericGrade(sub.grade);
        if (parsed != null) {
          scores.putIfAbsent(sub.studentId, () => []).add(parsed);
        }
      }
    }

    final entries = members.map((u) {
      final userScores = scores[u.uid];
      final avg = (userScores == null || userScores.isEmpty)
          ? null
          : userScores.reduce((a, b) => a + b) / userScores.length;
      return StudentRankEntry(
        user: u,
        completedCount: completed[u.uid] ?? 0,
        totalSnapshots: snapshots[u.uid] ?? 0,
        averageScore: avg,
      );
    }).toList();

    entries.sort((a, b) {
      final scoreCmp = (b.averageScore ?? -1).compareTo(a.averageScore ?? -1);
      if (scoreCmp != 0) return scoreCmp;
      final compCmp = b.completedCount.compareTo(a.completedCount);
      if (compCmp != 0) return compCmp;
      return b.totalSnapshots.compareTo(a.totalSnapshots);
    });

    return entries;
  }

  double? _parseNumericGrade(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(raw);
    if (match == null) return null;
    return double.tryParse(match.group(1)!);
  }

  @override
  Stream<List<Homework>> watchHomeworks(String projectId) => _poll(() async {
    final docs = await _homeworks(projectId).get();
    return docs.map((d) => Homework.fromMap(d.id, projectId, d.map)).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  });

  @override
  Future<void> createHomework({
    required String projectId,
    required AppUser mentor,
    required String title,
    required String description,
    DateTime? dueDate,
    List<DriveAttachment> attachments = const [],
  }) async {
    final now = DateTime.now();
    final homework = await _homeworks(projectId).add({
      'title': title,
      'description': description,
      'createdAt': now,
      if (dueDate != null) 'dueDate': dueDate,
      'attachments': attachments.map((a) => a.toMap()).toList(),
    });
    await _streamPosts(projectId).add({
      'type': StreamPostType.homework.name,
      'homeworkId': homework.id,
      'authorId': mentor.uid,
      'authorName': mentor.name,
      'title': 'New assignment: $title',
      'body': description,
      'attachments': attachments.map((a) => a.toMap()).toList(),
      'createdAt': now,
    });
  }

  @override
  Future<void> deleteHomework(String projectId, String homeworkId) async {
    final homeworkRef = _homeworks(projectId).document(homeworkId);
    if (!await homeworkRef.exists) return;
    final homeworkDoc = await homeworkRef.get();
    final homework = Homework.fromMap(homeworkId, projectId, homeworkDoc.map);

    final posts = await _getAllDocuments(_streamPosts(projectId));
    for (final post in posts) {
      final data = post.map;
      final postHomeworkId = data['homeworkId'] as String?;
      final isLinkedPost = postHomeworkId == homeworkId;
      final postDate = data['createdAt'];
      final createdAt = postDate is DateTime
          ? postDate
          : DateTime.tryParse('$postDate');
      final isLegacyLinkedPost =
          postHomeworkId == null &&
          data['type'] == StreamPostType.homework.name &&
          data['title'] == 'New assignment: ${homework.title}' &&
          data['body'] == homework.description &&
          createdAt?.isAtSameMomentAs(homework.createdAt) == true;
      if (isLinkedPost || isLegacyLinkedPost) {
        await _streamPosts(projectId).document(post.id).delete();
      }
    }

    final requestsCollection = _projects
        .document(projectId)
        .collection('liveShareRequests');
    final requests = await _getAllDocuments(requestsCollection);
    for (final request in requests) {
      if (request.map['homeworkId'] == homeworkId) {
        await requestsCollection.document(request.id).delete();
      }
    }

    await _deleteHomeworkSubcollections(projectId, homeworkId);
    await homeworkRef.delete();
  }

  @override
  Future<void> startSubmission(
    String projectId,
    String homeworkId,
    AppUser student,
  ) async {
    final ref = _submission(projectId, homeworkId, student.uid);
    if (await ref.exists) {
      await ref.update({'status': 'working'});
      return;
    }
    await ref.set({
      'status': 'working',
      'studentName': student.name,
      'startedAt': DateTime.now(),
      'snapshotCount': 0,
    });
  }

  @override
  Future<void> markSubmitted(
    String projectId,
    String homeworkId,
    String studentId,
  ) async {
    final ref = _submission(projectId, homeworkId, studentId);
    if (await ref.exists) {
      await ref.update({'status': 'submitted'});
    }
  }

  @override
  Future<void> saveSnapshot(
    String projectId,
    String homeworkId,
    String studentId,
    Map<String, dynamic> snapshot,
  ) async {
    final subRef = _submission(projectId, homeworkId, studentId);
    final n = (snapshot['n'] as num?)?.toInt() ?? 0;
    final rawSnapshotId = snapshot['snapshotId'];
    if (rawSnapshotId != null &&
        (rawSnapshotId is! String ||
            !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(rawSnapshotId))) {
      throw ArgumentError.value(rawSnapshotId, 'snapshotId');
    }
    final snapshots = subRef.collection('snapshots');
    final snapshotRef = snapshots.document((rawSnapshotId as String?) ?? '$n');
    final snapshotAlreadyExists = await snapshotRef.exists;
    await snapshotRef.set(snapshot);

    final countKey = '$projectId/$homeworkId/$studentId';
    final cachedCount = _snapshotCounts[countKey];
    final snapshotCount = snapshotAlreadyExists || cachedCount == null
        ? (await _getAllDocuments(snapshots)).length
        : cachedCount + 1;
    _snapshotCounts[countKey] = snapshotCount;
    await subRef.update({
      'lastSnapshotAt': DateTime.now(),
      'snapshotCount': snapshotCount,
    });
  }

  @override
  Future<void> setLiveShareRequest({
    required String projectId,
    required String homeworkId,
    required String homeworkTitle,
    required AppUser student,
    required String liveShareUrl,
  }) async {
    await _projects
        .document(projectId)
        .collection('liveShareRequests')
        .document(student.uid)
        .set({
          'studentId': student.uid,
          'studentName': student.name,
          'projectId': projectId,
          'homeworkId': homeworkId,
          'homeworkTitle': homeworkTitle,
          'liveShareUrl': liveShareUrl,
          'createdAt': DateTime.now().toIso8601String(),
        });
  }

  @override
  Future<void> clearLiveShareRequest(String projectId, String studentId) async {
    try {
      await _projects
          .document(projectId)
          .collection('liveShareRequests')
          .document(studentId)
          .delete();
    } catch (_) {}
  }

  @override
  Stream<List<LiveShareRequest>> watchLiveShareRequests(String projectId) {
    return _projects
        .document(projectId)
        .collection('liveShareRequests')
        .stream
        .map(
          (docs) =>
              docs
                  .map((d) => LiveShareRequest.fromMap(d.id, d.map))
                  .where((r) => r.liveShareUrl.isNotEmpty)
                  .toList()
                ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        );
  }

  @override
  Stream<List<Submission>> watchSubmissions(
    String projectId,
    String homeworkId,
  ) => _poll(() async {
    final docs = await _submissions(projectId, homeworkId).get();
    return docs.map((d) => Submission.fromMap(d.id, d.map)).toList()
      ..sort((a, b) => a.studentName.compareTo(b.studentName));
  });

  @override
  Stream<Submission?> watchMySubmission(
    String projectId,
    String homeworkId,
    String studentId,
  ) => _poll(() async {
    final ref = _submission(projectId, homeworkId, studentId);
    if (await ref.exists) {
      final doc = await ref.get();
      return Submission.fromMap(doc.id, doc.map);
    }
    return null;
  });

  @override
  Future<List<CodeSnapshot>> getSnapshots(
    String projectId,
    String homeworkId,
    String studentId,
  ) async {
    final docs = await _submission(
      projectId,
      homeworkId,
      studentId,
    ).collection('snapshots').get();
    final list = docs.map((d) => CodeSnapshot.fromMap(d.id, d.map)).toList()
      ..sort((a, b) {
        final timestampCompare = a.receivedAt.compareTo(b.receivedAt);
        return timestampCompare != 0 ? timestampCompare : a.n.compareTo(b.n);
      });
    return list;
  }

  @override
  Future<void> saveMentorReview({
    required String projectId,
    required String homeworkId,
    required String studentId,
    String? grade,
    String? mentorComment,
    String? aiReview,
  }) async {
    final ref = _submission(projectId, homeworkId, studentId);
    if (!await ref.exists) return;
    await ref.update({
      if (grade != null) 'grade': grade,
      if (mentorComment != null) 'mentorComment': mentorComment,
      if (aiReview != null) 'aiReview': aiReview,
      'reviewedAt': DateTime.now(),
    });
  }
}

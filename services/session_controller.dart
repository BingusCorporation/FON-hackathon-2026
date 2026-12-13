import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/services/backend.dart';
import 'package:mentorstvo_desktop/services/local_bridge.dart';
import 'package:mentorstvo_desktop/services/project_scaffolder.dart';

typedef JsonMap = Map<String, dynamic>;

class SessionController extends ChangeNotifier {
  SessionController(this._backend);

  final Backend _backend;
  final LocalBridge bridge = LocalBridge();
  StreamSubscription<JsonMap>? _sub;
  Future<void> _writeQueue = Future.value();

  Homework? active;
  AppUser? _activeStudent;
  int savedCount = 0;
  String? lastError;

  static const _maxPatchChars = 200000;

  Future<void> startWorking({
    required Homework homework,
    required AppUser student,
    ProjectTemplate template = ProjectTemplate.blank,
  }) async {
    lastError = null;
    savedCount = 0;
    _writeQueue = Future.value();

    await _backend.startSubmission(homework.projectId, homework.id, student);

    await _sub?.cancel();
    _activeStudent = student;
    bridge.autoAck = false;
    await bridge.start(
      submissionId: '${homework.projectId}/${homework.id}/${student.uid}',
    );
    _sub = bridge.messages.listen((m) {
      _writeQueue = _writeQueue.then((_) async {
        try {
          await _onMessage(m, homework, student.uid);
        } catch (e) {
          lastError = 'Processing extension message failed: $e';
          notifyListeners();
        }
      });
    });

    final folder = _workspaceFor(homework);
    await bridge.writeSessionFile(folder);
    await ProjectScaffolder.scaffold(
      Directory(folder),
      template,
      projectName: homework.title,
    );

    active = homework;
    notifyListeners();

    await _openVsCode(folder);
  }

  void _pushSidebarContent(Homework homework) {
    final description = homework.description.trim().isEmpty
        ? 'No description provided for "${homework.title}".'
        : homework.description.trim();

    final List<JsonMap> files = [];
    for (final att in homework.attachments) {
      final m = att.toMap();
      final id = (m['id'] ?? m['fileId'] ?? att.name).toString();
      final link = (m['url'] ?? m['webViewLink'] ?? m['link'] ?? '').toString();
      files.add({
        'id': id,
        'name': att.name,
        'type': 'text/plain',
        'text': link.isEmpty
            ? 'Google Drive File: ${att.name}'
            : 'Google Drive File: ${att.name}\nLink: $link',
      });
    }

    bridge.send({
      'type': 'sidebar_content',
      'text': description,
      'files': files,
    });
  }

  Future<void> finishAndSubmit(AppUser student) async {
    final hw = active;
    if (hw == null) return;
    await _writeQueue;
    await _backend.markSubmitted(hw.projectId, hw.id, student.uid);
    await stop();
  }

  Future<void> _onMessage(
    JsonMap msg,
    Homework homework,
    String studentId,
  ) async {
    final type = msg['type'];

    if (type == 'hello') {
      _pushSidebarContent(homework);
      return;
    }

    if (type == 'liveshare_started') {
      final url = (msg['url'] as String?)?.trim() ?? '';
      final student = _activeStudent;
      if (url.isNotEmpty && student != null) {
        try {
          await _backend.setLiveShareRequest(
            projectId: homework.projectId,
            homeworkId: homework.id,
            homeworkTitle: homework.title,
            student: student,
            liveShareUrl: url,
          );
        } catch (e) {
          lastError = 'Failed to notify mentor of Live Share: $e';
          notifyListeners();
        }
      }
      return;
    }

    if (type == 'liveshare_ended') {
      await _backend.clearLiveShareRequest(homework.projectId, studentId);
      return;
    }

    if (type != 'snapshot') return;

    try {
      final snap = JsonMap.from(msg)..remove('type');
      var patch = (snap['patch'] as String?) ?? '';
      snap['truncated'] = patch.length > _maxPatchChars;
      if (patch.length > _maxPatchChars) {
        patch = patch.substring(0, _maxPatchChars);
      }
      snap['patch'] = patch;
      snap['receivedAt'] = DateTime.now();

      await _backend.saveSnapshot(
        homework.projectId,
        homework.id,
        studentId,
        snap,
      );
      bridge.send({'type': 'snapshot_ack', 'n': msg['n']});
      savedCount++;
      lastError = null;
    } catch (e) {
      lastError = 'Saving snapshot ${msg['n']} failed: $e';
    }
    notifyListeners();
  }

  String _workspaceFor(Homework hw) {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return '$home/CodeMentor/${hw.projectId}/${hw.id}';
  }

  Future<void> _openVsCode(String folder) async {
    try {
      await Process.start('code', [folder], mode: ProcessStartMode.detached);
    } on ProcessException {
      throw Exception(
        "Couldn't run the 'code' command. Is VS Code installed and on PATH? "
        'You can open $folder manually.',
      );
    }
  }

  Future<void> stop() async {
    final hw = active;
    final st = _activeStudent;
    if (hw != null && st != null) {
      await _backend.clearLiveShareRequest(hw.projectId, st.uid);
    }
    await _sub?.cancel();
    _sub = null;
    await bridge.stop();
    active = null;
    _activeStudent = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    bridge.dispose();
    super.dispose();
  }
}

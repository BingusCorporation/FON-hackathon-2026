import 'package:flutter/foundation.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/services/backend.dart';
import 'package:mentorstvo_desktop/services/google_drive_service.dart';
import 'package:mentorstvo_desktop/services/session_controller.dart';

class AppState extends ChangeNotifier {
  AppState(this.backend) : session = SessionController(backend);

  final Backend backend;
  final SessionController session;
  AppUser? user;
  bool initializing = true;
  String? _signupSetupNotice;

  Future<void> init() async {
    user = await backend.restoreSession();
    initializing = false;
    notifyListeners();
  }

  Future<void> signIn(String email, String password) async {
    user = await backend.signIn(email, password);
    notifyListeners();
  }

  Future<void> signUp({
    required String name,
    required String email,
    required String password,
    required Role role,
  }) async {
    final signedUpUser = await backend.signUp(
      name: name,
      email: email,
      password: password,
      role: role,
    );

    _signupSetupNotice = null;
    if (role == Role.mentor) {
      try {
        await GoogleDriveService().signIn();
      } catch (e) {
        _signupSetupNotice =
            'Account created, but Google Drive sign-in did not finish: $e';
      }
    }

    user = signedUpUser;
    notifyListeners();
  }

  String? takeSignupSetupNotice() {
    final notice = _signupSetupNotice;
    _signupSetupNotice = null;
    return notice;
  }

  void addJoinedProject(String projectId) {
    if (user == null) return;
    user = user!.copyWith(
      projectIds: {...user!.projectIds, projectId}.toList(),
    );
    notifyListeners();
  }

  void removeJoinedProject(String projectId) {
    if (user == null) return;
    user = user!.copyWith(
      projectIds: user!.projectIds.where((id) => id != projectId).toList(),
    );
    notifyListeners();
  }

  Future<void> signOut() async {
    await session.stop();
    await backend.signOut();
    user = null;
    notifyListeners();
  }

  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }
}

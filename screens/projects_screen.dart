import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/screens/project_detail_screen.dart';
import 'package:mentorstvo_desktop/screens/report_tab.dart';
import 'package:mentorstvo_desktop/widgets/drive_attachments.dart';
import 'package:mentorstvo_desktop/widgets/session_banner.dart';
import 'package:mentorstvo_desktop/widgets/app_chrome.dart';

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({super.key});

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late Stream<List<Project>> _projectsStream;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(() {
        if (mounted) setState(() {});
      });

    final app = context.read<AppState>();
    _projectsStream = app.backend.watchProjects(app.user!);
    final setupNotice = app.takeSignupSetupNotice();
    if (setupNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(setupNotice),
            duration: const Duration(seconds: 8),
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _createProject() async {
    final app = context.read<AppState>();
    final title = TextEditingController();
    final description = TextEditingController();
    var resources = <DriveAttachment>[];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Create project'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: title,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Project / Course Name',
                      hintText: 'e.g. Algorithms & Data Structures 2026',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: description,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Course Banner / Syllabus & Materials (Google Drive)',
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  DriveAttachmentPicker(
                    attachments: resources,
                    onChanged: (list) => setDialogState(() => resources = list),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );

    final titleText = title.text.trim();
    final descText = description.text.trim();
    title.dispose();
    description.dispose();

    if (ok != true || titleText.isEmpty) return;

    final banner = resources
        .map((r) => r.directImageUrl)
        .whereType<String>()
        .firstOrNull;

    try {
      final created = await app.backend.createProject(
        title: titleText,
        description: descText,
        mentor: app.user!,
        bannerImageUrl: banner,
        resources: resources,
      );
      app.addJoinedProject(created.id);
      _toast('Project created! Join code: ${created.joinCode}');
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _joinProject() async {
    final app = context.read<AppState>();
    final codeCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Join project'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Ask your mentor for the 6-character project code.'),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                maxLength: 8,
                decoration: const InputDecoration(
                  labelText: 'Project code',
                  hintText: 'e.g. K7M9P2',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Join'),
          ),
        ],
      ),
    );

    final code = codeCtrl.text.trim();
    codeCtrl.dispose();

    if (ok != true || code.isEmpty) return;

    try {
      final project = await app.backend.joinProjectByCode(
        code: code,
        student: app.user!,
      );
      app.addJoinedProject(project.id);
      _toast('Joined "${project.title}"');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Widget _buildProjectsTab(AppUser user) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your projects',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user.isMentor
                          ? 'Manage your courses and mentor your community.'
                          : 'Pick up where you left off and keep learning.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: const Color(0xFFAFBAC9),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x221E88FF),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0x554A87D1)),
                ),
                child: Text(
                  user.isMentor ? 'MENTOR SPACE' : 'STUDENT SPACE',
                  style: const TextStyle(
                    color: Color(0xFF9EC4FF),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!user.isMentor) const SessionBanner(),
        Expanded(
          child: StreamBuilder<List<Project>>(
            stream: _projectsStream,
            builder: (context, snap) {
              if (snap.hasError && !snap.hasData) {
                return Center(child: Text('Error: ${snap.error}'));
              }
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final projects = snap.data!;
              if (projects.isEmpty) {
                return Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 36,
                        vertical: 32,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_open_outlined,
                            size: 56,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            user.isMentor
                                ? 'Your next course starts here'
                                : 'Ready to start learning?',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            user.isMentor
                                ? 'Create a project and share its code with students.'
                                : 'Join a project with the code from your mentor.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: const Color(0xFFAFBAC9)),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              return GridView.builder(
                padding: const EdgeInsets.all(20),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 380,
                  mainAxisExtent: 210,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                itemCount: projects.length,
                itemBuilder: (_, i) {
                  final project = projects[i];
                  return _ProjectCard(
                    project: project,
                    isMentor: user.isMentor,
                    onCopyCode: () {
                      Clipboard.setData(
                        ClipboardData(text: project.joinCode),
                      );
                      _toast('Copied join code ${project.joinCode}');
                    },
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ProjectDetailScreen(project: project),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final user = app.user!;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const ProgramentorWordmark(fontSize: 20),
            const SizedBox(width: 16),
            Chip(
              label: Text(
                '${user.name} · ${user.isMentor ? 'Mentor' : 'Student'}',
                style: const TextStyle(fontSize: 12),
              ),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.folder_outlined), text: 'Projects'),
            Tab(icon: Icon(Icons.bug_report_outlined), text: 'Report'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: app.signOut,
          ),
        ],
      ),
      floatingActionButton: _tabController.index == 0
          ? FloatingActionButton.extended(
              onPressed: user.isMentor ? _createProject : _joinProject,
              icon: Icon(user.isMentor ? Icons.add : Icons.group_add),
              label: Text(user.isMentor ? 'New project' : 'Join project'),
            )
          : null,
      body: TabBarView(
        controller: _tabController,
        children: [_buildProjectsTab(user), const ReportTab()],
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.isMentor,
    required this.onCopyCode,
    required this.onTap,
  });

  final Project project;
  final bool isMentor;
  final VoidCallback onCopyCode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                image: project.bannerImageUrl != null
                    ? DecorationImage(
                        image: NetworkImage(project.bannerImageUrl!),
                        fit: BoxFit.cover,
                        colorFilter: ColorFilter.mode(
                          Colors.black.withValues(alpha: 0.45),
                          BlendMode.darken,
                        ),
                      )
                    : null,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: project.bannerImageUrl != null
                                    ? Colors.white
                                    : scheme.onPrimaryContainer,
                              ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isMentor
                              ? '${project.memberIds.length} student(s)'
                              : 'Mentor: ${project.mentorName}',
                          style: TextStyle(
                            fontSize: 12,
                            color: project.bannerImageUrl != null
                                ? Colors.white.withValues(alpha: 0.9)
                                : scheme.onPrimaryContainer.withValues(
                                    alpha: 0.8,
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.copy, size: 14),
                    label: Text(
                      project.joinCode,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    onPressed: onCopyCode,
                    tooltip: 'Copy join code',
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        project.description.isEmpty
                            ? 'No description provided.'
                            : project.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (project.resources.isNotEmpty)
                      Row(
                        children: [
                          Icon(
                            Icons.attach_file,
                            size: 14,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${project.resources.length} course file(s)',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
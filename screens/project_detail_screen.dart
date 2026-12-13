import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/screens/submissions_screen.dart';
import 'package:mentorstvo_desktop/screens/project_messages_screen.dart';
import 'package:mentorstvo_desktop/services/project_scaffolder.dart';
import 'package:mentorstvo_desktop/widgets/drive_attachments.dart';
import 'package:mentorstvo_desktop/widgets/session_banner.dart';

Future<ProjectTemplate?> showTemplatePickerDialog(
  BuildContext context, {
  required String homeworkTitle,
}) {
  return showDialog<ProjectTemplate>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Choose a project template'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Select starter files for "$homeworkTitle".'),
              const SizedBox(height: 12),
              for (final template in ProjectTemplate.values)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  title: Text(template.label),
                  subtitle: Text(template.subtitle),
                  onTap: () => Navigator.pop(ctx, template),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}

class ProjectDetailScreen extends StatefulWidget {
  const ProjectDetailScreen({super.key, required this.project});

  final Project project;

  @override
  State<ProjectDetailScreen> createState() => _ProjectDetailScreenState();
}

class _ProjectDetailScreenState extends State<ProjectDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final Stream<List<ProjectStreamPost>> _streamPosts;
  late final Stream<List<Homework>> _homeworks;

  late Project _project;

  @override
  void initState() {
    super.initState();
    _project = widget.project;
    _tabController = TabController(length: 5, vsync: this);
    final backend = context.read<AppState>().backend;
    _streamPosts = backend.watchProjectStream(_project.id);
    _homeworks = backend.watchHomeworks(_project.id);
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

  Future<void> _deleteProject() async {
    final app = context.read<AppState>();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete project?'),
        content: Text(
          'Delete "${_project.title}" and all of its assignments, submissions, and stream posts? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete project'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await app.backend.deleteProject(project: _project, mentor: app.user!);
      app.removeJoinedProject(_project.id);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('Project deleted')));
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _saveMeetUrl(String meetUrl) async {
    await context.read<AppState>().backend.updateProjectMeetUrl(
      projectId: _project.id,
      meetUrl: meetUrl,
    );
    if (!mounted) return;
    setState(() => _project = _project.copyWith(meetUrl: meetUrl));
  }

  Future<void> _manageProjectResources() async {
    final app = context.read<AppState>();
    var current = [..._project.resources];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Course Materials & Banner (Google Drive)'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Upload syllabus files, slides, or a cover image to Google Drive. Only links are saved in the project.',
                  ),
                  const SizedBox(height: 12),
                  DriveAttachmentPicker(
                    attachments: current,
                    onChanged: (list) => setDialogState(() => current = list),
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
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (ok != true) return;

    final banner = current
        .map((r) => r.directImageUrl)
        .whereType<String>()
        .firstOrNull;

    try {
      await app.backend.updateProjectResources(
        projectId: _project.id,
        bannerImageUrl: banner,
        resources: current,
      );
      if (!mounted) return;
      setState(() {
        _project = Project(
          id: _project.id,
          title: _project.title,
          description: _project.description,
          joinCode: _project.joinCode,
          mentorId: _project.mentorId,
          mentorName: _project.mentorName,
          memberIds: _project.memberIds,
          createdAt: _project.createdAt,
          bannerImageUrl: banner,
          resources: current,
          meetUrl: _project.meetUrl,
        );
      });
      _toast('Course materials updated');
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _createAnnouncementOrMaterial({
    StreamPostType initialType = StreamPostType.announcement,
  }) async {
    final app = context.read<AppState>();
    final titleCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    var postType = initialType;
    var attachments = <DriveAttachment>[];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            postType == StreamPostType.material
                ? 'Post Course Material'
                : 'Post to Project Stream',
          ),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (app.user!.isMentor) ...[
                    SegmentedButton<StreamPostType>(
                      segments: const [
                        ButtonSegment(
                          value: StreamPostType.announcement,
                          icon: Icon(Icons.campaign_outlined),
                          label: Text('Announcement'),
                        ),
                        ButtonSegment(
                          value: StreamPostType.material,
                          icon: Icon(Icons.folder_special_outlined),
                          label: Text('Material / Resource'),
                        ),
                      ],
                      selected: {postType},
                      onSelectionChanged: (s) =>
                          setDialogState(() => postType = s.first),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: titleCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: postType == StreamPostType.material
                          ? 'Material Title'
                          : 'Subject / Title',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: bodyCtrl,
                    minLines: 3,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      labelText: 'Message / Description',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Attachments (stored on Google Drive)',
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  DriveAttachmentPicker(
                    attachments: attachments,
                    onChanged: (list) =>
                        setDialogState(() => attachments = list),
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
              child: const Text('Post'),
            ),
          ],
        ),
      ),
    );

    final title = titleCtrl.text.trim();
    final body = bodyCtrl.text.trim();
    titleCtrl.dispose();
    bodyCtrl.dispose();

    if (ok != true || (title.isEmpty && body.isEmpty)) return;

    try {
      await app.backend.createStreamPost(
        projectId: _project.id,
        type: postType,
        author: app.user!,
        title: title.isEmpty ? 'Announcement' : title,
        body: body,
        attachments: attachments,
      );
      _toast('Posted to stream');
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _newHomework() async {
    final app = context.read<AppState>();
    final title = TextEditingController();
    final description = TextEditingController();
    DateTime? dueDate;
    var attachments = <DriveAttachment>[];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Workload / Assignment'),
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
                      labelText: 'Assignment Title',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: description,
                    minLines: 4,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      labelText: 'Instructions / Problem statement',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.event),
                        label: Text(
                          dueDate == null
                              ? 'Set due date (optional)'
                              : 'Due: ${_formatDate(dueDate!)}',
                        ),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: DateTime.now().add(
                              const Duration(days: 7),
                            ),
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(
                              const Duration(days: 365),
                            ),
                          );
                          if (picked != null) {
                            setDialogState(() => dueDate = picked);
                          }
                        },
                      ),
                      if (dueDate != null)
                        IconButton(
                          tooltip: 'Clear due date',
                          icon: const Icon(Icons.close),
                          onPressed: () => setDialogState(() => dueDate = null),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Starter Files, Diagrams & Reference Material (Google Drive)',
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  DriveAttachmentPicker(
                    attachments: attachments,
                    onChanged: (list) =>
                        setDialogState(() => attachments = list),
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
              child: const Text('Assign'),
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

    try {
      await app.backend.createHomework(
        projectId: _project.id,
        mentor: app.user!,
        title: titleText,
        description: descText,
        dueDate: dueDate,
        attachments: attachments,
      );
      _toast('Assignment posted');
    } catch (e) {
      _toast('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.read<AppState>().user!;
    final isMentor = user.isMentor;

    return Scaffold(
      appBar: AppBar(
        title: Text(_project.title),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.forum_outlined), text: 'Stream'),
            Tab(icon: Icon(Icons.assignment_outlined), text: 'Classwork'),
            Tab(icon: Icon(Icons.people_outline), text: 'People & Ranks'),
            Tab(icon: Icon(Icons.video_call_outlined), text: 'Google Meet'),
            Tab(icon: Icon(Icons.chat_bubble_outline), text: 'Messages'),
          ],
        ),
        actions: [
          if (isMentor && user.uid == _project.mentorId)
            IconButton(
              tooltip: 'Delete project',
              icon: const Icon(Icons.delete_outline),
              onPressed: _deleteProject,
            ),
          if (isMentor)
            PopupMenuButton<String>(
              tooltip: 'Add workload or material',
              icon: const Icon(Icons.add_circle_outline),
              onSelected: (val) {
                if (val == 'homework') _newHomework();
                if (val == 'material') {
                  _createAnnouncementOrMaterial(
                    initialType: StreamPostType.material,
                  );
                }
                if (val == 'course_files') _manageProjectResources();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'homework',
                  child: ListTile(
                    leading: Icon(Icons.assignment_add),
                    title: Text('Add assignment / workload'),
                    dense: true,
                  ),
                ),
                PopupMenuItem(
                  value: 'material',
                  child: ListTile(
                    leading: Icon(Icons.upload_file),
                    title: Text('Upload material / image'),
                    dense: true,
                  ),
                ),
                PopupMenuItem(
                  value: 'course_files',
                  child: ListTile(
                    leading: Icon(Icons.folder_shared),
                    title: Text('Edit course materials & banner'),
                    dense: true,
                  ),
                ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ActionChip(
              avatar: const Icon(Icons.key, size: 16),
              label: Text(
                'Code: ${_project.joinCode}',
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _project.joinCode));
                _toast('Copied join code ${_project.joinCode}');
              },
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!isMentor) const SessionBanner(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _StreamTab(
                  project: _project,
                  streamPosts: _streamPosts,
                  isMentor: isMentor,
                  onCompose: _createAnnouncementOrMaterial,
                  onEditResources: _manageProjectResources,
                ),
                _ClassworkTab(
                  project: _project,
                  homeworks: _homeworks,
                  user: user,
                  onNewHomework: _newHomework,
                  onUploadMaterial: () => _createAnnouncementOrMaterial(
                    initialType: StreamPostType.material,
                  ),
                  onToast: _toast,
                ),
                _PeopleAndRankTab(project: _project),
                _MeetTab(
                  project: _project,
                  isMentor: isMentor && user.uid == _project.mentorId,
                  onSave: _saveMeetUrl,
                ),
                ProjectMessagesTab(project: _project, currentUser: user),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _MeetTab extends StatefulWidget {
  const _MeetTab({
    required this.project,
    required this.isMentor,
    required this.onSave,
  });

  final Project project;
  final bool isMentor;
  final Future<void> Function(String meetUrl) onSave;

  @override
  State<_MeetTab> createState() => _MeetTabState();
}

class _MeetTabState extends State<_MeetTab> {
  late final TextEditingController _meetUrlController;
  bool _isSaving = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _meetUrlController = TextEditingController(text: widget.project.meetUrl);
  }

  @override
  void didUpdateWidget(covariant _MeetTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project.meetUrl != widget.project.meetUrl) {
      _meetUrlController.text = widget.project.meetUrl;
    }
  }

  @override
  void dispose() {
    _meetUrlController.dispose();
    super.dispose();
  }

  Future<void> _openUrl(Uri uri) async {
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (launched || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open Google Meet')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not open Google Meet: $e')));
    }
  }

  Future<void> _removeMeetUrl() async {
    setState(() => _isSaving = true);
    try {
      await widget.onSave('');
      if (!mounted) return;
      _meetUrlController.clear();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Google Meet link removed')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove meeting link: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _save() async {
    final meetUrl = _meetUrlController.text.trim();
    if (_parseGoogleMeetUrl(meetUrl) == null) {
      setState(() {
        _validationError =
            'Enter a Google Meet link, such as https://meet.google.com/abc-defg-hij.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _validationError = null;
    });
    try {
      await widget.onSave(meetUrl);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Google Meet link saved')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save meeting link: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meetUrl = widget.project.meetUrl.trim();
    final meetUri = _parseGoogleMeetUrl(meetUrl);
    final hasMeetUrl = meetUri != null;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.video_call_outlined,
                          size: 32,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Google Meet',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      hasMeetUrl
                          ? 'The class meeting link is ready.'
                          : widget.isMentor
                          ? 'Create a meeting, then save its link here so students can join.'
                          : 'Your mentor has not added a meeting link yet.',
                    ),
                    if (hasMeetUrl) ...[
                      const SizedBox(height: 16),
                      SelectableText(meetUrl),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            icon: const Icon(Icons.video_call),
                            label: const Text('Join meeting'),
                            onPressed: () => _openUrl(meetUri),
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.copy),
                            label: const Text('Copy link'),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: meetUrl));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Meeting link copied'),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                    if (widget.isMentor) ...[
                      const SizedBox(height: 20),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Create a meeting in Google Meet'),
                        onPressed: () =>
                            _openUrl(Uri.parse('https://meet.google.com/new')),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _meetUrlController,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: 'Class meeting link',
                          hintText: 'https://meet.google.com/abc-defg-hij',
                          errorText: _validationError,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        icon: const Icon(Icons.save_outlined),
                        label: Text(
                          hasMeetUrl ? 'Update meeting link' : 'Save link',
                        ),
                        onPressed: _isSaving ? null : _save,
                      ),
                      if (hasMeetUrl)
                        TextButton.icon(
                          icon: const Icon(Icons.link_off),
                          label: const Text('Remove meeting link'),
                          onPressed: _isSaving ? null : _removeMeetUrl,
                        ),
                    ],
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

Uri? _parseGoogleMeetUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'meet.google.com' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      uri.pathSegments.isEmpty ||
      uri.pathSegments.first == 'new') {
    return null;
  }
  return uri;
}

// TAB 1: GENERAL STREAM (Kept alive across tab switches)
class _StreamTab extends StatefulWidget {
  const _StreamTab({
    required this.project,
    required this.streamPosts,
    required this.isMentor,
    required this.onCompose,
    required this.onEditResources,
  });

  final Project project;
  final Stream<List<ProjectStreamPost>> streamPosts;
  final bool isMentor;
  final Future<void> Function({StreamPostType initialType}) onCompose;
  final VoidCallback onEditResources;

  @override
  State<_StreamTab> createState() => _StreamTabState();
}

class _StreamTabState extends State<_StreamTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  String _formatDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final currentUid = context.read<AppState>().user?.uid;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: scheme.primaryContainer,
                image: widget.project.bannerImageUrl != null
                    ? DecorationImage(
                        image: NetworkImage(widget.project.bannerImageUrl!),
                        fit: BoxFit.cover,
                        colorFilter: ColorFilter.mode(
                          Colors.black.withOpacity(0.45),
                          BlendMode.darken,
                        ),
                      )
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.project.title,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: widget.project.bannerImageUrl != null
                          ? Colors.white
                          : scheme.onPrimaryContainer,
                    ),
                  ),
                  if (widget.project.description.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      widget.project.description,
                      style: TextStyle(
                        color: widget.project.bannerImageUrl != null
                            ? Colors.white.withOpacity(0.92)
                            : scheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.person, size: 16),
                        label: Text('Mentor: ${widget.project.mentorName}'),
                      ),
                      Chip(
                        avatar: const Icon(Icons.key, size: 16),
                        label: Text('Join code: ${widget.project.joinCode}'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (widget.project.resources.isNotEmpty) ...[
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.folder_special_outlined, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            'Course Resources & Syllabus',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const Spacer(),
                          if (widget.isMentor)
                            TextButton(
                              onPressed: widget.onEditResources,
                              child: const Text('Edit'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      DriveAttachmentList(
                        attachments: widget.project.resources,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => widget.onCompose(),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      CircleAvatar(
                        child: Icon(
                          widget.isMentor
                              ? Icons.campaign_outlined
                              : Icons.chat_bubble_outline,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          widget.isMentor
                              ? 'Announce something or upload material to your class...'
                              : 'Share a question or update with your class...',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      if (widget.isMentor)
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.upload_file, size: 18),
                          label: const Text('Add Material'),
                          onPressed: () => widget.onCompose(
                            initialType: StreamPostType.material,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            StreamBuilder<List<ProjectStreamPost>>(
              stream: widget.streamPosts,
              builder: (context, snap) {
                if (snap.hasError && !snap.hasData) {
                  return Center(child: Text('Error: ${snap.error}'));
                }
                if (!snap.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final posts = snap.data!;
                if (posts.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                      child: Text(
                        'No posts in the stream yet. Share an announcement or course material above.',
                      ),
                    ),
                  );
                }

                return Column(
                  children: posts.map((post) {
                    final icon = switch (post.type) {
                      StreamPostType.homework => Icons.assignment_outlined,
                      StreamPostType.material => Icons.folder_open_outlined,
                      StreamPostType.announcement => Icons.campaign_outlined,
                    };

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(child: Icon(icon, size: 20)),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        post.title,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                      Text(
                                        '${post.authorName} · ${_formatDate(post.createdAt)}',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (widget.isMentor ||
                                    post.authorId == currentUid)
                                  IconButton(
                                    tooltip: 'Delete post',
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                    onPressed: () => context
                                        .read<AppState>()
                                        .backend
                                        .deleteStreamPost(
                                          widget.project.id,
                                          post.id,
                                        ),
                                  ),
                              ],
                            ),
                            if (post.body.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Text(post.body),
                            ],
                            if (post.attachments.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              DriveAttachmentList(
                                attachments: post.attachments,
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// TAB 2: CLASSWORK (Kept alive across tab switches)
class _ClassworkTab extends StatefulWidget {
  const _ClassworkTab({
    required this.project,
    required this.homeworks,
    required this.user,
    required this.onNewHomework,
    required this.onUploadMaterial,
    required this.onToast,
  });

  final Project project;
  final Stream<List<Homework>> homeworks;
  final AppUser user;
  final VoidCallback onNewHomework;
  final VoidCallback onUploadMaterial;
  final ValueChanged<String> onToast;

  @override
  State<_ClassworkTab> createState() => _ClassworkTabState();
}

class _ClassworkTabState extends State<_ClassworkTab>
    with AutomaticKeepAliveClientMixin {
  final Map<String, Stream<Submission?>> _mySubmissionStreams = {};

  @override
  bool get wantKeepAlive => true;

  Stream<Submission?> _streamForMySubmission(Homework hw) {
    return _mySubmissionStreams.putIfAbsent(
      hw.id,
      () => context.read<AppState>().backend.watchMySubmission(
        widget.project.id,
        hw.id,
        widget.user.uid,
      ),
    );
  }

  Future<void> _startWorking(Homework hw) async {
    final app = context.read<AppState>();
    final isAlreadyActive = app.session.active?.id == hw.id;

    var template = ProjectTemplate.blank;
    if (!isAlreadyActive) {
      final picked = await showTemplatePickerDialog(
        context,
        homeworkTitle: hw.title,
      );
      if (picked == null) return; // User cancelled
      template = picked;
    }

    try {
      await app.session.startWorking(
        homework: hw,
        student: widget.user,
        template: template,
      );
    } catch (e) {
      widget.onToast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _deleteHomework(Homework hw) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete homework?'),
        content: Text('Remove "${hw.title}" from this project?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await context.read<AppState>().backend.deleteHomework(
        widget.project.id,
        hw.id,
      );
      _mySubmissionStreams.remove(hw.id);
    } catch (e) {
      widget.onToast('$e');
    }
  }

  String _formatDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isMentor = widget.user.isMentor;

    return Column(
      children: [
        if (isMentor)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('Add workload'),
                  onPressed: widget.onNewHomework,
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Upload course material'),
                  onPressed: widget.onUploadMaterial,
                ),
              ],
            ),
          ),
        Expanded(
          child: StreamBuilder<List<Homework>>(
            stream: widget.homeworks,
            builder: (context, snap) {
              if (snap.hasError && !snap.hasData) {
                return Center(child: Text('Error: ${snap.error}'));
              }
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final items = snap.data!;
              if (items.isEmpty) {
                return Center(
                  child: Text(
                    isMentor
                        ? 'No assignments yet. Click "Add workload" to post homework with Google Drive files.'
                        : 'No homework assigned in this project yet.',
                  ),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final hw = items[i];

                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  hw.title,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                              ),
                              if (hw.dueDate != null)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Chip(
                                    avatar: const Icon(
                                      Icons.schedule,
                                      size: 15,
                                    ),
                                    label: Text(
                                      'Due ${_formatDate(hw.dueDate!)}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              if (isMentor) ...[
                                FilledButton.tonalIcon(
                                  icon: const Icon(Icons.code, size: 18),
                                  label: const Text('Review submissions'),
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => SubmissionsScreen(
                                          project: widget.project,
                                          homework: hw,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Delete homework',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => _deleteHomework(hw),
                                ),
                              ] else
                                Selector<AppState, bool>(
                                  selector: (_, app) =>
                                      app.session.active?.id == hw.id,
                                  builder: (_, isCurrentActive, __) =>
                                      FilledButton.icon(
                                        icon: Icon(
                                          isCurrentActive
                                              ? Icons.open_in_new
                                              : Icons.play_arrow,
                                        ),
                                        label: Text(
                                          isCurrentActive
                                              ? 'Reopen VS Code'
                                              : 'Start working',
                                        ),
                                        onPressed: () => _startWorking(hw),
                                      ),
                                ),
                            ],
                          ),
                          if (hw.description.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(hw.description),
                          ],
                          if (hw.attachments.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            DriveAttachmentList(attachments: hw.attachments),
                          ],
                          if (!isMentor)
                            StreamBuilder<Submission?>(
                              stream: _streamForMySubmission(hw),
                              builder: (_, subSnap) {
                                if (!subSnap.hasData || subSnap.data == null) {
                                  return const SizedBox.shrink();
                                }

                                final mySub = subSnap.data!;
                                final hasGrade =
                                    mySub.grade != null &&
                                    mySub.grade!.isNotEmpty;
                                final hasComment =
                                    mySub.mentorComment != null &&
                                    mySub.mentorComment!.isNotEmpty;

                                return Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(top: 12),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            mySub.status == 'submitted'
                                                ? Icons.check_circle
                                                : Icons.timelapse,
                                            size: 16,
                                            color: mySub.status == 'submitted'
                                                ? Colors.green
                                                : null,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Status: ${mySub.status.toUpperCase()} · ${mySub.snapshotCount} snapshot(s)',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12,
                                            ),
                                          ),
                                          if (hasGrade) ...[
                                            const SizedBox(width: 12),
                                            Chip(
                                              avatar: const Icon(
                                                Icons.grade,
                                                size: 14,
                                              ),
                                              label: Text(
                                                'Grade: ${mySub.grade}',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ],
                                        ],
                                      ),
                                      if (hasComment) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          'Mentor feedback: ${mySub.mentorComment}',
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// TAB 3: PEOPLE & RANK LIST (Kept alive across tab switches)
class _PeopleAndRankTab extends StatefulWidget {
  const _PeopleAndRankTab({required this.project});
  final Project project;

  @override
  State<_PeopleAndRankTab> createState() => _PeopleAndRankTabState();
}

class _PeopleAndRankTabState extends State<_PeopleAndRankTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<StudentRankEntry>> _rankingFuture;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _rankingFuture = context.read<AppState>().backend.getProjectLeaderboard(
      widget.project,
    );
  }

  void _refresh() {
    setState(() {
      _rankingFuture = context.read<AppState>().backend.getProjectLeaderboard(
        widget.project,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final currentUid = context.read<AppState>().user?.uid;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Mentor',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: scheme.primary,
              ),
            ),
            const Divider(),
            ListTile(
              leading: CircleAvatar(
                child: Text(
                  widget.project.mentorName.isNotEmpty
                      ? widget.project.mentorName[0].toUpperCase()
                      : 'M',
                ),
              ),
              title: Text(widget.project.mentorName),
              subtitle: const Text('Course Instructor'),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Text(
                  'Class Leaderboard & Students (${widget.project.memberIds.length})',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: scheme.primary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Refresh rankings',
                  icon: const Icon(Icons.refresh),
                  onPressed: _refresh,
                ),
              ],
            ),
            const Divider(),
            FutureBuilder<List<StudentRankEntry>>(
              future: _rankingFuture,
              builder: (context, snap) {
                if (snap.hasError && !snap.hasData) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Could not load rankings: ${snap.error}'),
                  );
                }
                if (!snap.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final entries = snap.data!;
                if (entries.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No students enrolled yet. Share join code "${widget.project.joinCode}" to invite students.',
                    ),
                  );
                }

                return Column(
                  children: [
                    for (var i = 0; i < entries.length; i++) ...[
                      Builder(
                        builder: (context) {
                          final entry = entries[i];
                          final isMe = entry.user.uid == currentUid;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            color: isMe
                                ? scheme.primaryContainer.withOpacity(0.45)
                                : null,
                            shape: isMe
                                ? RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: scheme.primary,
                                      width: 1.5,
                                    ),
                                  )
                                : null,
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: i == 0
                                    ? Colors.amber.shade700
                                    : i == 1
                                    ? Colors.blueGrey.shade400
                                    : i == 2
                                    ? Colors.brown.shade400
                                    : scheme.secondaryContainer,
                                foregroundColor: i < 3
                                    ? Colors.white
                                    : scheme.onSecondaryContainer,
                                child: Text('#${i + 1}'),
                              ),
                              title: Row(
                                children: [
                                  Text(
                                    entry.user.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (isMe) ...[
                                    const SizedBox(width: 8),
                                    Chip(
                                      label: const Text(
                                        'You',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ],
                                ],
                              ),
                              subtitle: Text(
                                'Completed: ${entry.completedCount} · '
                                'Snapshots: ${entry.totalSnapshots}',
                              ),
                              trailing: Chip(
                                label: Text(
                                  entry.averageScore == null
                                      ? 'Unranked'
                                      : 'Avg: ${entry.averageScore!.toStringAsFixed(1)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

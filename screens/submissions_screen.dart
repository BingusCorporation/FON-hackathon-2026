import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/services/ai_reviewer.dart';
import 'package:mentorstvo_desktop/services/live_share_launcher.dart';

class SubmissionsScreen extends StatefulWidget {
  const SubmissionsScreen({
    super.key,
    required this.project,
    required this.homework,
  });

  final Project project;
  final Homework homework;

  @override
  State<SubmissionsScreen> createState() => _SubmissionsScreenState();
}

class _SubmissionsScreenState extends State<SubmissionsScreen> {
  late final Stream<List<Submission>> _submissions = context
      .read<AppState>()
      .backend
      .watchSubmissions(widget.project.id, widget.homework.id);
  late final Stream<List<LiveShareRequest>> _liveShareRequests = context
      .read<AppState>()
      .backend
      .watchLiveShareRequests(widget.project.id);

  final AiReviewer _reviewer = AiReviewer();
  Submission? _selectedStudent;
  List<CodeSnapshot> _snapshots = [];
  int _selectedIndex = 0;
  bool _loadingSnapshots = false;
  bool _generatingAi = false;
  bool _savingReview = false;

  String? _aiReviewText;
  final _gradeCtrl = TextEditingController();
  final _commentCtrl = TextEditingController();

  @override
  void dispose() {
    _gradeCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openLiveShare(LiveShareRequest request) async {
    try {
      final launched = await openLiveShareInVsCode(request.liveShareUrl);
      if (!launched) {
        _toast(
          'Could not open VS Code. Check that VS Code and Live Share are installed.',
        );
        return;
      }
      _toast(
        'Opening ${request.studentName} in VS Code. Sign in to Live Share there if prompted.',
      );
    } catch (e) {
      _toast('Could not open Live Share in VS Code: $e');
    }
  }

  Future<void> _selectStudent(Submission sub) async {
    setState(() {
      _selectedStudent = sub;
      _loadingSnapshots = true;
      _snapshots = [];
      _selectedIndex = 0;
      _aiReviewText = sub.aiReview;
      _gradeCtrl.text = sub.grade ?? '';
      _commentCtrl.text = sub.mentorComment ?? '';
    });

    try {
      final list = await context.read<AppState>().backend.getSnapshots(
        widget.project.id,
        widget.homework.id,
        sub.studentId,
      );
      if (!mounted) return;
      setState(() {
        _snapshots = list;
        _selectedIndex = list.isEmpty ? 0 : list.length - 1;
        _loadingSnapshots = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingSnapshots = false);
      _toast('Failed to load snapshots: $e');
    }
  }

  Future<void> _runAiReview() async {
    final sub = _selectedStudent;
    if (sub == null) return;

    setState(() => _generatingAi = true);
    try {
      final review = await _reviewer.reviewSubmission(
        homework: widget.homework,
        submission: sub,
        snapshots: _snapshots,
      );
      if (!mounted) return;
      setState(() {
        _aiReviewText = review;
        _generatingAi = false;
      });

      await context.read<AppState>().backend.saveMentorReview(
        projectId: widget.project.id,
        homeworkId: widget.homework.id,
        studentId: sub.studentId,
        aiReview: review,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _generatingAi = false);
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _saveFeedback() async {
    final sub = _selectedStudent;
    if (sub == null) return;

    setState(() => _savingReview = true);
    try {
      final app = context.read<AppState>();
      await app.backend.saveMentorReview(
        projectId: widget.project.id,
        homeworkId: widget.homework.id,
        studentId: sub.studentId,
        grade: _gradeCtrl.text.trim(),
        mentorComment: _commentCtrl.text.trim(),
        aiReview: _aiReviewText,
      );

      if (app.session.bridge.hasClient && _commentCtrl.text.trim().isNotEmpty) {
        app.session.bridge.send({
          'type': 'mentor_comment',
          'homeworkId': widget.homework.id,
          'grade': _gradeCtrl.text.trim(),
          'comment': _commentCtrl.text.trim(),
        });
      }

      if (!mounted) return;
      setState(() => _savingReview = false);
      _toast('Grade & feedback saved for ${sub.studentName}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingReview = false);
      _toast('Failed to save review: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.homework.title} — Submissions')),
      body: Row(
        children: [
          // Left pane: Student list
          SizedBox(
            width: 280,
            child: StreamBuilder<List<Submission>>(
              stream: _submissions,
              builder: (context, snap) {
                if (snap.hasError && !snap.hasData) {
                  return Center(child: Text('Error: ${snap.error}'));
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = snap.data!;
                if (list.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'No students have started this assignment yet.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }

                return StreamBuilder<List<LiveShareRequest>>(
                  stream: _liveShareRequests,
                  builder: (context, liveShareSnapshot) {
                    final requestsByStudent = {
                      for (final request
                          in liveShareSnapshot.data ??
                              const <LiveShareRequest>[])
                        if (request.homeworkId == widget.homework.id)
                          request.studentId: request,
                    };

                    return Column(
                      children: [
                        if (liveShareSnapshot.hasError)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.warning_amber),
                            title: const Text('Live Share status unavailable'),
                            subtitle: Text('${liveShareSnapshot.error}'),
                          ),
                        Expanded(
                          child: ListView.separated(
                            itemCount: list.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final sub = list[i];
                              final selected =
                                  _selectedStudent?.studentId == sub.studentId;
                              final liveShareRequest =
                                  requestsByStudent[sub.studentId];
                              return ListTile(
                                selected: selected,
                                leading: CircleAvatar(
                                  child: Text(
                                    sub.studentName.isNotEmpty
                                        ? sub.studentName[0].toUpperCase()
                                        : '?',
                                  ),
                                ),
                                title: Text(sub.studentName),
                                subtitle: Text(
                                  '${sub.status} · ${sub.snapshotCount} snapshot(s)'
                                  '${sub.grade != null && sub.grade!.isNotEmpty ? ' · Grade: ${sub.grade}' : ''}',
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (liveShareRequest != null)
                                      IconButton(
                                        tooltip: 'Open Live Share in VS Code',
                                        icon: const Icon(Icons.video_call),
                                        onPressed: () =>
                                            _openLiveShare(liveShareRequest),
                                      ),
                                    sub.status == 'submitted'
                                        ? const Icon(
                                            Icons.check_circle,
                                            color: Colors.green,
                                          )
                                        : const Icon(Icons.timelapse),
                                  ],
                                ),
                                onTap: () => _selectStudent(sub),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          const VerticalDivider(width: 1),
          // Right pane: Code Timeline + AI Review + Mentor Grading
          Expanded(
            child: _selectedStudent == null
                ? const Center(
                    child: Text('Select a student on the left to review.'),
                  )
                : _loadingSnapshots
                ? const Center(child: CircularProgressIndicator())
                : _buildReviewWorkspace(),
          ),
        ],
      ),
    );
  }

  Widget _buildReviewWorkspace() {
    final hasSnapshots = _snapshots.isNotEmpty;

    return Row(
      children: [
        // Center: Code Diff Viewer (or Empty Submission Notice)
        Expanded(
          flex: 3,
          child: hasSnapshots
              ? _buildSnapshotInspector()
              : _buildEmptySubmissionPane(),
        ),
        const VerticalDivider(width: 1),
        // Far Right: AI Overview + Mentor Grade & Comment Panel
        SizedBox(
          width: 390,
          child: _buildAiAndGradingPanel(hasSnapshots: hasSnapshots),
        ),
      ],
    );
  }

  Widget _buildEmptySubmissionPane() {
    final sub = _selectedStudent!;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Card(
          margin: const EdgeInsets.all(24),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.code_off_rounded,
                  size: 48,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  'No Code Snapshots Recorded',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${sub.studentName} has started this assignment (${sub.status}), '
                  'but no code snapshots have been received yet.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                  onPressed: () => _selectStudent(sub),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSnapshotInspector() {
    final current = _snapshots[_selectedIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Snapshot #${current.n} of ${_snapshots.length}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (current.exitCode != null)
                    Chip(
                      label: Text('Exit code: ${current.exitCode}'),
                      backgroundColor: current.exitCode == 0
                          ? Colors.green.withOpacity(0.10)
                          : Colors.red.withOpacity(0.10),
                      visualDensity: VisualDensity.compact,
                    ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Refresh snapshots',
                    icon: const Icon(Icons.refresh),
                    onPressed: () => _selectStudent(_selectedStudent!),
                  ),
                ],
              ),
              if (_snapshots.length > 1)
                Slider(
                  value: _selectedIndex.toDouble(),
                  min: 0,
                  max: (_snapshots.length - 1).toDouble(),
                  divisions: _snapshots.length - 1,
                  label: 'Snapshot #${current.n}',
                  onChanged: (v) => setState(() => _selectedIndex = v.round()),
                ),
              if (current.filesChanged.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: current.filesChanged
                      .map(
                        (f) => Chip(
                          avatar: const Icon(Icons.description, size: 14),
                          label: Text(f, style: const TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                        ),
                      )
                      .toList(),
                ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _DiffView(patch: current.patch),
          ),
        ),
      ],
    );
  }

  Widget _buildAiAndGradingPanel({required bool hasSnapshots}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              const Icon(Icons.auto_awesome, size: 20),
              const SizedBox(width: 8),
              Text(
                'AI Overview',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                icon: _generatingAi
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome, size: 16),
                label: Text(_aiReviewText == null ? 'Generate' : 'Regenerate'),
                onPressed: _generatingAi ? null : _runAiReview,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _aiReviewText == null
                ? Text(
                    hasSnapshots
                        ? 'Generate an AI summary of code changes, potential issues, and a suggested grade.'
                        : 'Generate an AI summary and checklist for this submission.',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                : SelectableText(
                    _aiReviewText!,
                    style: const TextStyle(fontSize: 13, height: 1.45),
                  ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Mentor Evaluation',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _gradeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Grade (e.g. 92/100 or A)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _commentCtrl,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Comment / Feedback to Student',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                icon: _savingReview
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send, size: 16),
                label: const Text('Save Grade & Send Comment'),
                onPressed: _savingReview ? null : _saveFeedback,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class SnapshotPatchView extends StatelessWidget {
  const SnapshotPatchView({super.key, required this.patch});
  final String patch;

  @override
  Widget build(BuildContext context) {
    final lines = patch.split('\n');
    var section = 'header'; // 'header' | 'code' | 'output'

    final spans = <TextSpan>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];

      if (line.startsWith('--- ')) {
        section = 'code';
      } else if (line.startsWith('@@ Program Output @@') ||
          line.startsWith('@@ Diagnostics & Exceptions @@')) {
        section = 'output';
      }

      Color? bgColor;
      Color? foregroundColor;
      FontWeight weight = FontWeight.normal;

      if (line.startsWith('--- ') || line.startsWith('@@ ')) {
        weight = FontWeight.bold;
      } else if (section == 'code' &&
          (line.startsWith('+') || line.startsWith('-'))) {
        bgColor = Colors.amber.withValues(
          alpha: 0.28,
        ); // Yellow highlight for code
      } else if (section == 'output' && line.trim().isNotEmpty) {
        bgColor = Colors.green.withValues(
          alpha: 0.25,
        ); // Green highlight for output
        foregroundColor = Colors.white;
      }

      spans.add(
        TextSpan(
          text: i == lines.length - 1 ? line : '$line\n',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            fontWeight: weight,
            backgroundColor: bgColor,
            color: foregroundColor,
          ),
        ),
      );
    }

    return SelectableText.rich(TextSpan(children: spans));
  }
}

class _DiffView extends StatelessWidget {
  const _DiffView({required this.patch});
  final String patch;

  @override
  Widget build(BuildContext context) {
    if (patch.trim().isEmpty) {
      return const Text('(Empty diff)');
    }
    final lines = patch.split('\n');
    return SelectableText.rich(
      TextSpan(
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          height: 1.4,
        ),
        children: lines.map((line) {
          Color? bg;
          Color? fg;
          if (line.startsWith('+') && !line.startsWith('+++')) {
            bg = Colors.green.withOpacity(0.14);
            fg = Colors.green.shade900;
          } else if (line.startsWith('-') && !line.startsWith('---')) {
            bg = Colors.red.withOpacity(0.14);
            fg = Colors.red.shade900;
          } else if (line.startsWith('@@')) {
            fg = Colors.indigo;
          }
          return TextSpan(
            text: '$line\n',
            style: TextStyle(backgroundColor: bg, color: fg),
          );
        }).toList(),
      ),
    );
  }
}

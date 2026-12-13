import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/services/report_service.dart';

class ReportTab extends StatefulWidget {
  const ReportTab({super.key});

  @override
  State<ReportTab> createState() => _ReportTabState();
}

class _ReportTabState extends State<ReportTab>
    with AutomaticKeepAliveClientMixin {
  final _service = ReportService();
  final _subjectCtrl = TextEditingController();
  final _detailsCtrl = TextEditingController();
  final _stepsCtrl = TextEditingController();

  ReportCategory _category = ReportCategory.bug;
  bool _submitting = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _detailsCtrl.dispose();
    _stepsCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final user = context.read<AppState>().user;
    if (user == null) return;

    final subject = _subjectCtrl.text.trim();
    final details = _detailsCtrl.text.trim();
    if (subject.isEmpty || details.isEmpty) {
      setState(() {
        _isError = true;
        _statusMessage = 'Please fill in both a subject and a description.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final result = await _service.submitReport(
        user: user,
        category: _category,
        subject: subject,
        details: details,
        stepsToReproduce: _category == ReportCategory.bug
            ? _stepsCtrl.text
            : null,
      );
      if (!mounted) return;
      _subjectCtrl.clear();
      _detailsCtrl.clear();
      _stepsCtrl.clear();
      setState(() {
        _isError = false;
        _statusMessage = result.message;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage =
            'Could not send automatically ($e). You can still send it using your email app below.';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openMailApp() async {
    final user = context.read<AppState>().user;
    if (user == null) return;

    final subject = _subjectCtrl.text.trim().isEmpty
        ? _category.label
        : _subjectCtrl.text.trim();
    final details = _detailsCtrl.text.trim();

    final opened = await _service.openInMailClient(
      user: user,
      category: _category,
      subject: subject,
      details: details,
      stepsToReproduce: _category == ReportCategory.bug
          ? _stepsCtrl.text
          : null,
    );

    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not open a local email app. Email ikazmaj08@gmail.com directly.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final user = context.watch<AppState>().user!;
    final scheme = Theme.of(context).colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.feedback_outlined,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Report a Bug or Share a Recommendation',
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'All reports are sent to ${ReportService.recipientEmail}',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: const Color(0xFFAFBAC9)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Chip(
                          avatar: const Icon(Icons.person_outline, size: 16),
                          label: Text('${user.name} (${user.email})'),
                          visualDensity: VisualDensity.compact,
                        ),
                        Chip(
                          avatar: const Icon(Icons.mail_outline, size: 16),
                          label: const Text(ReportService.recipientEmail),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SegmentedButton<ReportCategory>(
                      segments: const [
                        ButtonSegment(
                          value: ReportCategory.bug,
                          icon: Icon(Icons.bug_report_outlined),
                          label: Text('Bug Report'),
                        ),
                        ButtonSegment(
                          value: ReportCategory.recommendation,
                          icon: Icon(Icons.lightbulb_outline),
                          label: Text('Recommendation'),
                        ),
                        ButtonSegment(
                          value: ReportCategory.complaint,
                          icon: Icon(Icons.report_problem_outlined),
                          label: Text('Complaint'),
                        ),
                      ],
                      selected: {_category},
                      onSelectionChanged: (selection) =>
                          setState(() => _category = selection.first),
                    ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: _subjectCtrl,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'Subject',
                        hintText: _category == ReportCategory.bug
                            ? 'e.g. Snapshot count not updating after run'
                            : 'e.g. Add dark/light theme toggle',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _detailsCtrl,
                      minLines: 4,
                      maxLines: 8,
                      decoration: InputDecoration(
                        labelText: _category == ReportCategory.bug
                            ? 'What happened?'
                            : 'Describe your recommendation or complaint',
                        alignLabelWithHint: true,
                      ),
                    ),
                    if (_category == ReportCategory.bug) ...[
                      const SizedBox(height: 14),
                      TextField(
                        controller: _stepsCtrl,
                        minLines: 2,
                        maxLines: 5,
                        decoration: const InputDecoration(
                          labelText: 'Steps to reproduce (optional)',
                          hintText: '1. Open project...\n2. Click...',
                          alignLabelWithHint: true,
                        ),
                      ),
                    ],
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _isError
                              ? scheme.error.withValues(alpha: 0.14)
                              : Colors.green.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _isError
                                ? scheme.error.withValues(alpha: 0.5)
                                : Colors.green.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            color: _isError ? scheme.error : Colors.greenAccent,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      alignment: WrapAlignment.end,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _submitting ? null : _openMailApp,
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('Send via Email App'),
                        ),
                        FilledButton.icon(
                          onPressed: _submitting ? null : _submit,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send, size: 18),
                          label: Text(
                            _submitting ? 'Sending...' : 'Send Report',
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
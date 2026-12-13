import 'package:flutter/material.dart';

import 'package:mentorstvo_desktop/models/bug_hunt_config.dart';

class BugHuntEditor extends StatefulWidget {
  const BugHuntEditor({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final BugHuntConfig value;
  final ValueChanged<BugHuntConfig> onChanged;

  @override
  State<BugHuntEditor> createState() => _BugHuntEditorState();
}

class _BugHuntEditorState extends State<BugHuntEditor> {
  late TextEditingController _fileCtrl;
  late TextEditingController _symptomCtrl;
  late TextEditingController _hintCtrl;
  late TextEditingController _codeCtrl;

  @override
  void initState() {
    super.initState();
    _fileCtrl = TextEditingController(text: widget.value.targetFile);
    _symptomCtrl = TextEditingController(text: widget.value.symptom);
    _hintCtrl = TextEditingController(text: widget.value.hint);
    _codeCtrl = TextEditingController(text: widget.value.brokenCode);
  }

  @override
  void dispose() {
    _fileCtrl.dispose();
    _symptomCtrl.dispose();
    _hintCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(BugHuntConfig preset) {
    _fileCtrl.text = preset.targetFile;
    _symptomCtrl.text = preset.symptom;
    _hintCtrl.text = preset.hint;
    _codeCtrl.text = preset.brokenCode;
    widget.onChanged(preset);
  }

  void _emit({
    String? language,
    String? title,
    String? targetFile,
    String? symptom,
    String? hint,
    String? brokenCode,
    int? culpritLine,
  }) {
    final code = brokenCode ?? _codeCtrl.text;
    final lineCount = code.split('\n').length.clamp(1, 10000);
    final safeLine = (culpritLine ?? widget.value.culpritLine).clamp(
      1,
      lineCount,
    );

    widget.onChanged(
      BugHuntConfig(
        language: language ?? widget.value.language,
        title: title ?? widget.value.title,
        symptom: symptom ?? _symptomCtrl.text,
        targetFile: targetFile ?? _fileCtrl.text,
        brokenCode: code,
        culpritLine: safeLine,
        hint: hint ?? _hintCtrl.text,
        maxAttempts: widget.value.maxAttempts,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = _codeCtrl.text.split('\n');
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Quick Presets:',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
            for (final preset in BugHuntPresets.all)
              ActionChip(
                avatar: const Icon(Icons.bug_report_outlined, size: 15),
                label: Text('${preset.language.toUpperCase()} · ${preset.title}'),
                onPressed: () => _applyPreset(preset),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: widget.value.language,
                decoration: const InputDecoration(
                  labelText: 'Language',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'python', child: Text('Python')),
                  DropdownMenuItem(value: 'cpp', child: Text('C++')),
                  DropdownMenuItem(value: 'java', child: Text('Java')),
                  DropdownMenuItem(value: 'csharp', child: Text('C#')),
                  DropdownMenuItem(
                    value: 'javascript',
                    child: Text('JavaScript'),
                  ),
                ],
                onChanged: (lang) {
                  if (lang == null) return;
                  final presets = BugHuntPresets.forLanguage(lang);
                  if (presets.isNotEmpty) {
                    _applyPreset(presets.first);
                  } else {
                    _emit(language: lang);
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _fileCtrl,
                decoration: const InputDecoration(
                  labelText: 'Starter file name',
                  hintText: 'main.py',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => _emit(targetFile: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _symptomCtrl,
          decoration: const InputDecoration(
            labelText: 'Bug symptom (shown to students)',
            hintText: 'What goes wrong when this code runs?',
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => _emit(symptom: v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _hintCtrl,
          decoration: const InputDecoration(
            labelText: 'Hint (unlocked after 2 wrong guesses)',
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => _emit(hint: v),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _codeCtrl,
          minLines: 6,
          maxLines: 12,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
          decoration: const InputDecoration(
            labelText: 'Broken starter code (opens directly in VS Code)',
            border: OutlineInputBorder(),
            alignLabelWithHint: true,
          ),
          onChanged: (v) {
            setState(() {});
            _emit(brokenCode: v);
          },
        ),
        const SizedBox(height: 12),
        Text(
          'Click the Culprit Line (currently Line ${widget.value.culpritLine}):',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        Container(
          constraints: const BoxConstraints(maxHeight: 190),
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: lines.length,
            itemBuilder: (_, idx) {
              final lineNo = idx + 1;
              final isCulprit = lineNo == widget.value.culpritLine;
              return InkWell(
                onTap: () => _emit(culpritLine: lineNo),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  color: isCulprit
                      ? Colors.redAccent.withValues(alpha: 0.22)
                      : null,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        child: Text(
                          '$lineNo',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            color: isCulprit
                                ? Colors.redAccent
                                : scheme.onSurfaceVariant,
                            fontWeight: isCulprit
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          lines[idx].isEmpty ? ' ' : lines[idx],
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if (isCulprit)
                        const Text(
                          'CULPRIT',
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
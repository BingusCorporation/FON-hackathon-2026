import 'package:flutter/material.dart';
import 'package:mentorstvo_desktop/services/project_scaffolder.dart';

Future<ProjectTemplate?> showTemplatePickerDialog(
  BuildContext context, {
  required String homeworkTitle,
}) {
  return showDialog<ProjectTemplate>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Start "$homeworkTitle"'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Choose a starter template to generate initial files, or start with a blank workspace:',
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: ProjectTemplate.values.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (_, i) {
                  final t = ProjectTemplate.values[i];
                  return Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(_iconFor(t)),
                      title: Text(
                        t.label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(t.subtitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pop(ctx, t),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.note_add_outlined, size: 18),
          label: const Text('Blank Project'),
          onPressed: () => Navigator.pop(ctx, ProjectTemplate.blank),
        ),
      ],
    ),
  );
}

IconData _iconFor(ProjectTemplate t) => switch (t) {
      ProjectTemplate.blank => Icons.folder_open_outlined,
      ProjectTemplate.cpp => Icons.memory_outlined,
      ProjectTemplate.csharp => Icons.code,
      ProjectTemplate.html => Icons.web_outlined,
      ProjectTemplate.python => Icons.terminal_outlined,
      ProjectTemplate.javascript => Icons.javascript_outlined,
      ProjectTemplate.java => Icons.coffee_outlined,
    };
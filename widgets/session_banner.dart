import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:mentorstvo_desktop/app_state.dart';

class SessionBanner extends StatelessWidget {
  const SessionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final s = app.session;

    return ListenableBuilder(
      listenable: Listenable.merge([s, s.bridge.connected]),
      builder: (_, __) {
        if (s.active == null) return const SizedBox.shrink();
        final connected = s.bridge.connected.value;

        return Card(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          color: Theme.of(context).colorScheme.secondaryContainer,
          child: ListTile(
            leading: Icon(
              connected ? Icons.link : Icons.link_off,
              color: connected ? Colors.green.shade700 : null,
            ),
            title: Text(
              'Working on: ${s.active!.title}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              'VS Code extension: ${connected ? 'connected' : 'waiting for VS Code'}'
              ' · snapshots saved: ${s.savedCount}'
              '${s.lastError != null ? '\n${s.lastError}' : ''}',
            ),
            trailing: FilledButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('Turn in'),
              onPressed: () async {
                await s.finishAndSubmit(app.user!);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Assignment turned in!')),
                  );
                }
              },
            ),
          ),
        );
      },
    );
  }
}
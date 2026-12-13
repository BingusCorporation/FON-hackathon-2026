import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/services/live_share_launcher.dart';

class LiveShareNotificationBanner extends StatefulWidget {
  const LiveShareNotificationBanner({
    super.key,
    required this.projectId,
    required this.onToast,
  });

  final String projectId;
  final ValueChanged<String> onToast;

  @override
  State<LiveShareNotificationBanner> createState() =>
      _LiveShareNotificationBannerState();
}

class _LiveShareNotificationBannerState
    extends State<LiveShareNotificationBanner> {
  late final Stream<List<LiveShareRequest>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = context.read<AppState>().backend.watchLiveShareRequests(
      widget.projectId,
    );
  }

  Future<void> _openLiveShare(LiveShareRequest req) async {
    try {
      final launched = await openLiveShareInVsCode(req.liveShareUrl);
      if (!launched) {
        widget.onToast(
          'Could not open VS Code. Check that VS Code and Live Share are installed.',
        );
        return;
      }
      widget.onToast('Opening ${req.studentName}\'s shared code in VS Code...');
    } catch (e) {
      widget.onToast('Could not open Live Share in VS Code: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return StreamBuilder<List<LiveShareRequest>>(
      stream: _stream,
      builder: (context, snap) {
        final requests = snap.data ?? const [];
        if (requests.isEmpty) return const SizedBox.shrink();

        return Column(
          children: [
            for (final req in requests)
              Material(
                color: scheme.tertiaryContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.cast_connected,
                        color: scheme.onTertiaryContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${req.studentName} is sharing code on "${req.homeworkTitle}" via Live Share',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                      ),
                      FilledButton.icon(
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Go to Shared Code'),
                        onPressed: () => _openLiveShare(req),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Dismiss notification',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => context
                            .read<AppState>()
                            .backend
                            .clearLiveShareRequest(
                              widget.projectId,
                              req.studentId,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

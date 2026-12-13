import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/models.dart';

class ProjectMessagesTab extends StatefulWidget {
  const ProjectMessagesTab({
    super.key,
    required this.project,
    required this.currentUser,
  });

  final Project project;
  final AppUser currentUser;

  @override
  State<ProjectMessagesTab> createState() => _ProjectMessagesTabState();
}

class _ProjectMessagesTabState extends State<ProjectMessagesTab> {
  late final Stream<List<DirectConversation>> _conversations;

  @override
  void initState() {
    super.initState();
    _conversations = context.read<AppState>().backend.watchDirectConversations(
      projectId: widget.project.id,
      userId: widget.currentUser.uid,
    );
  }

  Future<void> _startConversation() async {
    final backend = context.read<AppState>().backend;
    try {
      final participants = await backend.getProjectParticipants(widget.project);
      if (!mounted) return;
      final contacts = participants
          .where((user) => user.uid != widget.currentUser.uid)
          .toList();
      if (contacts.isEmpty) {
        _showMessage('There are no other project members to message yet.');
        return;
      }

      final recipient = await showDialog<AppUser>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('New message'),
          content: SizedBox(
            width: 380,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final contact in contacts)
                  ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        contact.name.isEmpty
                            ? '?'
                            : contact.name[0].toUpperCase(),
                      ),
                    ),
                    title: Text(contact.name),
                    subtitle: Text(contact.isMentor ? 'Professor' : 'Student'),
                    onTap: () => Navigator.pop(context, contact),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (recipient == null || !mounted) return;

      final conversation = await backend.openDirectConversation(
        project: widget.project,
        currentUser: widget.currentUser,
        otherUser: recipient,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DirectMessageScreen(
            projectId: widget.project.id,
            conversation: conversation,
            currentUser: widget.currentUser,
          ),
        ),
      );
    } catch (error) {
      if (mounted) _showMessage('Could not start conversation: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Private conversations in ${widget.project.title}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              FilledButton.icon(
                onPressed: _startConversation,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('New message'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: StreamBuilder<List<DirectConversation>>(
            stream: _conversations,
            builder: (context, snapshot) {
              if (snapshot.hasError && !snapshot.hasData) {
                return Center(
                  child: Text('Could not load messages: ${snapshot.error}'),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final conversations = snapshot.data!;
              if (conversations.isEmpty) {
                return const Center(
                  child: Text('No conversations yet. Start a private message.'),
                );
              }

              return ListView.separated(
                itemCount: conversations.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final conversation = conversations[index];
                  final otherId = conversation.otherParticipantId(
                    widget.currentUser.uid,
                  );
                  final isMine =
                      conversation.lastSenderId == widget.currentUser.uid;
                  return ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        conversation.displayNameFor(otherId).isEmpty
                            ? '?'
                            : conversation
                                  .displayNameFor(otherId)[0]
                                  .toUpperCase(),
                      ),
                    ),
                    title: Text(conversation.displayNameFor(otherId)),
                    subtitle: Text(
                      conversation.lastMessage.isEmpty
                          ? 'Start your conversation'
                          : '${isMine ? 'You: ' : ''}${conversation.lastMessage}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DirectMessageScreen(
                          projectId: widget.project.id,
                          conversation: conversation,
                          currentUser: widget.currentUser,
                        ),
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

class DirectMessageScreen extends StatefulWidget {
  const DirectMessageScreen({
    super.key,
    required this.projectId,
    required this.conversation,
    required this.currentUser,
  });

  final String projectId;
  final DirectConversation conversation;
  final AppUser currentUser;

  @override
  State<DirectMessageScreen> createState() => _DirectMessageScreenState();
}

class _DirectMessageScreenState extends State<DirectMessageScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  late final Stream<List<DirectMessage>> _messages;
  bool _sending = false;
  int _lastRenderedMessageCount = -1;

  String get _recipientName => widget.conversation.displayNameFor(
    widget.conversation.otherParticipantId(widget.currentUser.uid),
  );

  @override
  void initState() {
    super.initState();
    _messages = context.read<AppState>().backend.watchDirectMessages(
      projectId: widget.projectId,
      conversationId: widget.conversation.id,
    );
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      await context.read<AppState>().backend.sendDirectMessage(
        projectId: widget.projectId,
        conversationId: widget.conversation.id,
        sender: widget.currentUser,
        text: text,
      );
      _messageController.clear();
      if (_scrollController.hasClients) {
        await _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send message: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_recipientName)),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<DirectMessage>>(
              stream: _messages,
              builder: (context, snapshot) {
                if (snapshot.hasError && !snapshot.hasData) {
                  return Center(
                    child: Text(
                      'Could not load conversation: ${snapshot.error}',
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final messages = snapshot.data!;
                if (messages.isEmpty) {
                  _lastRenderedMessageCount = 0;
                  return Center(
                    child: Text('Send a private message to $_recipientName.'),
                  );
                }

                final messageCountChanged =
                    messages.length != _lastRenderedMessageCount;
                final shouldStickToBottom =
                    _lastRenderedMessageCount == -1 ||
                    !_scrollController.hasClients ||
                    _scrollController.position.extentAfter < 120;
                _lastRenderedMessageCount = messages.length;
                if (messageCountChanged && shouldStickToBottom) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (_scrollController.hasClients) {
                      _scrollController.jumpTo(
                        _scrollController.position.maxScrollExtent,
                      );
                    }
                  });
                }

                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index];
                    final isMine = message.senderId == widget.currentUser.uid;
                    final scheme = Theme.of(context).colorScheme;
                    return Align(
                      alignment: isMine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 520),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: isMine
                              ? scheme.primaryContainer
                              : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!isMine)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  message.senderName,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ),
                            SelectableText(message.text),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _sendMessage(),
                      decoration: const InputDecoration(
                        hintText: 'Write a message',
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Send message',
                    onPressed: _sending ? null : _sendMessage,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

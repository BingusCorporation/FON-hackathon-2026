import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/services/google_drive_service.dart';

Future<void> openExternalUrl(String url) async {
  if (Platform.isWindows) {
    await Process.start('cmd', ['/c', 'start', '', url]);
  } else if (Platform.isMacOS) {
    await Process.start('open', [url]);
  } else {
    await Process.start('xdg-open', [url]);
  }
}

class DriveAttachmentList extends StatelessWidget {
  const DriveAttachmentList({
    super.key,
    required this.attachments,
    this.onRemove,
  });

  final List<DriveAttachment> attachments;
  final void Function(int index)? onRemove;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < attachments.length; i++) ...[
          _AttachmentTile(
            attachment: attachments[i],
            onRemove: onRemove == null ? null : () => onRemove!(i),
          ),
          if (i < attachments.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _AttachmentTile extends StatelessWidget {
  const _AttachmentTile({
    required this.attachment,
    this.onRemove,
  });

  final DriveAttachment attachment;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final imageUrl = attachment.directImageUrl;

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (imageUrl != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: Image.network(
                imageUrl,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ListTile(
            dense: true,
            leading: Icon(
              attachment.isImage
                  ? Icons.image_outlined
                  : Icons.insert_drive_file_outlined,
            ),
            title: Text(
              attachment.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              attachment.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Copy Drive link',
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: attachment.url));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Link copied')),
                    );
                  },
                ),
                IconButton(
                  tooltip: 'Open in browser',
                  icon: const Icon(Icons.open_in_new, size: 18),
                  onPressed: () => openExternalUrl(attachment.url),
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: onRemove,
                  ),
              ],
            ),
            onTap: () => openExternalUrl(attachment.url),
          ),
        ],
      ),
    );
  }
}

class DriveAttachmentPicker extends StatefulWidget {
  const DriveAttachmentPicker({
    super.key,
    required this.attachments,
    required this.onChanged,
  });

  final List<DriveAttachment> attachments;
  final ValueChanged<List<DriveAttachment>> onChanged;

  @override
  State<DriveAttachmentPicker> createState() => _DriveAttachmentPickerState();
}

class _DriveAttachmentPickerState extends State<DriveAttachmentPicker> {
  final _drive = GoogleDriveService();
  bool _uploading = false;

  Future<void> _uploadFromDisk() async {
    final file = await _drive.pickLocalFile();
    if (file == null) return;

    setState(() => _uploading = true);
    try {
      final uploaded = await _drive.uploadFile(file);
      widget.onChanged([...widget.attachments, uploaded]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _pasteDriveLink() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Attach Google Drive Link'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Display Name (e.g. Lecture 3 Slides.pdf)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: urlCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Google Drive / Resource URL',
                  hintText: 'https://drive.google.com/file/d/...',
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
            child: const Text('Attach'),
          ),
        ],
      ),
    );

    final url = urlCtrl.text.trim();
    final name = nameCtrl.text.trim();
    urlCtrl.dispose();
    nameCtrl.dispose();

    if (ok != true || url.isEmpty) return;
    final att = _drive.fromSharedLink(title: name, url: url);
    widget.onChanged([...widget.attachments, att]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              icon: _uploading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text(_uploading ? 'Uploading to Drive...' : 'Upload file / image'),
              onPressed: _uploading ? null : _uploadFromDisk,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.add_link, size: 18),
              label: const Text('Paste Drive link'),
              onPressed: _uploading ? null : _pasteDriveLink,
            ),
          ],
        ),
        if (widget.attachments.isNotEmpty) ...[
          const SizedBox(height: 10),
          DriveAttachmentList(
            attachments: widget.attachments,
            onRemove: (idx) {
              final next = [...widget.attachments]..removeAt(idx);
              widget.onChanged(next);
            },
          ),
        ],
      ],
    );
  }
}
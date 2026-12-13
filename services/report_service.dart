import 'dart:convert';
import 'dart:io';

import 'package:mentorstvo_desktop/models.dart';
import 'package:url_launcher/url_launcher.dart';

enum ReportCategory {
  bug('Bug Report', 'Something is broken or crashing'),
  recommendation('Recommendation', 'Suggest a new feature or improvement'),
  complaint('Complaint / Other', 'General feedback or issue');

  const ReportCategory(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

class ReportSubmissionResult {
  const ReportSubmissionResult({
    required this.sentDirectly,
    required this.message,
  });

  final bool sentDirectly;
  final String message;
}

class ReportService {
  static const recipientEmail = 'ikazmaj08@gmail.com';

  Future<ReportSubmissionResult> submitReport({
    required AppUser user,
    required ReportCategory category,
    required String subject,
    required String details,
    String? stepsToReproduce,
  }) async {
    final cleanSubject = subject.trim();
    final cleanDetails = details.trim();
    final cleanSteps = stepsToReproduce?.trim() ?? '';

    final fullSubject = '[Programentor ${category.label}] $cleanSubject';
    final bodyBuffer = StringBuffer()
      ..writeln('Category: ${category.label}')
      ..writeln('From: ${user.name} (${user.email})')
      ..writeln('Role: ${user.isMentor ? 'Mentor' : 'Student'}')
      ..writeln('User ID: ${user.uid}')
      ..writeln(
        'Platform: ${Platform.operatingSystem} (${Platform.operatingSystemVersion})',
      )
      ..writeln()
      ..writeln('Details:')
      ..writeln(cleanDetails);

    if (cleanSteps.isNotEmpty) {
      bodyBuffer
        ..writeln()
        ..writeln('Steps to Reproduce:')
        ..writeln(cleanSteps);
    }

    final uri = Uri.parse('https://formsubmit.co/ajax/$recipientEmail');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);

    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.headers.set('Accept', 'application/json');
      req.headers.set('Origin', 'https://programentor.app');
      req.headers.set('Referer', 'https://programentor.app/');
      req.write(
        jsonEncode({
          'name': user.name,
          'email': user.email,
          '_replyto': user.email,
          '_subject': fullSubject,
          '_template': 'table',
          '_captcha': 'false',
          'category': category.label,
          'role': user.isMentor ? 'Mentor' : 'Student',
          'platform': Platform.operatingSystem,
          'message': bodyBuffer.toString(),
        }),
      );

      final res = await req.close().timeout(const Duration(seconds: 20));
      final rawBody = await res.transform(utf8.decoder).join();

      if (res.statusCode >= 200 && res.statusCode < 300) {
        return const ReportSubmissionResult(
          sentDirectly: true,
          message: 'Report sent to $recipientEmail. Thank you for your feedback!',
        );
      }

      throw HttpException(
        'Email service returned ${res.statusCode}: $rawBody',
        uri: uri,
      );
    } finally {
      client.close();
    }
  }

  Future<bool> openInMailClient({
    required AppUser user,
    required ReportCategory category,
    required String subject,
    required String details,
    String? stepsToReproduce,
  }) {
    final cleanSubject = '[Programentor ${category.label}] ${subject.trim()}';
    final body = StringBuffer()
      ..writeln('From: ${user.name} (${user.email})')
      ..writeln('Role: ${user.isMentor ? 'Mentor' : 'Student'}')
      ..writeln('Platform: ${Platform.operatingSystem}')
      ..writeln()
      ..writeln(details.trim());

    if (stepsToReproduce != null && stepsToReproduce.trim().isNotEmpty) {
      body
        ..writeln()
        ..writeln('Steps to reproduce:')
        ..writeln(stepsToReproduce.trim());
    }

    final mailtoUri = Uri(
      scheme: 'mailto',
      path: recipientEmail,
      query:
          'subject=${Uri.encodeComponent(cleanSubject)}'
          '&body=${Uri.encodeComponent(body.toString())}',
    );

    return launchUrl(mailtoUri, mode: LaunchMode.externalApplication);
  }
}
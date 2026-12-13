import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mentorstvo_desktop/models.dart';

class AiReviewer {
  AiReviewer() : _apiKey = _resolveKey();

  final String _apiKey;

  static const _model = 'gemini-3.5-flash-lite';

  static String _resolveKey() {
    const defined = String.fromEnvironment('GEMINI_API_KEY');
    if (defined.isNotEmpty) return defined;

    final fromEnv = Platform.environment['GEMINI_API_KEY'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      return fromEnv.trim();
    }

    if (kDebugMode) {
      final envFile = File('.env');
      if (envFile.existsSync()) {
        for (final rawLine in envFile.readAsLinesSync()) {
          final line = rawLine.trim();
          if (line.isEmpty || line.startsWith('#')) continue;
          if (line.startsWith('GEMINI_API_KEY=')) {
            return line
                .substring('GEMINI_API_KEY='.length)
                .trim()
                .replaceAll(RegExp(r'^["\x27]|["\x27]$'), '');
          }
        }
      }
    }

    return '';
  }

  /// Generates a structured review of a student's homework submission.
  /// Handles submissions with no recorded code snapshots gracefully.
  Future<String> reviewSubmission({
    required Homework homework,
    required Submission submission,
    required List<CodeSnapshot> snapshots,
  }) async {
    if (_apiKey.trim().isEmpty) {
      throw Exception('AI review service is currently unavailable.');
    }

    final hasAnyCode =
        snapshots.isNotEmpty && snapshots.any((s) => s.patch.trim().isNotEmpty);

    final prompt = hasAnyCode
        ? _buildCodePrompt(homework, submission, snapshots)
        : _buildEmptyPrompt(homework, submission);

    return _callGemini(prompt);
  }

  String _buildEmptyPrompt(Homework hw, Submission sub) {
    return '''
You are an expert programming mentor reviewing a student's assignment in CodeMentor.

Assignment Title: ${hw.title}
Assignment Instructions: ${hw.description.isEmpty ? '(No detailed instructions provided)' : hw.description}
Student: ${sub.studentName}
Submission Status: ${sub.status}
Recorded Snapshots: 0 (The student initialized or submitted the assignment, but no code commits or snapshots were recorded.)

Provide a concise, helpful mentor report in Markdown with these exact sections:
1. **Submission Status**: Note clearly that 0 code snapshots were recorded (the student has not pushed any code changes from VS Code yet).
2. **Expected Solution Checklist**: Based on the assignment title and instructions, list 3–4 key requirements the student's solution should satisfy.
3. **Suggested Mentor Comment**: Write a short, encouraging 2-sentence message the mentor can send to the student reminding them to record and submit their code.
''';
  }

  String _buildCodePrompt(
    Homework hw,
    Submission sub,
    List<CodeSnapshot> snapshots,
  ) {
    final recent = snapshots.length > 8
        ? snapshots.sublist(snapshots.length - 8)
        : snapshots;

    final timeline = StringBuffer();
    for (final s in recent) {
      timeline.writeln(
        '--- Snapshot #${s.n} (exitCode:${s.exitCode ?? 'unknown'}) ---',
      );
      if (s.filesChanged.isNotEmpty) {
        timeline.writeln('Files: ${s.filesChanged.join(', ')}');
      }
      timeline.writeln(s.patch);
      timeline.writeln();
    }

    return '''
You are an expert programming mentor reviewing a student's incremental coding timeline in CodeMentor.

Assignment Title: ${hw.title}
Assignment Instructions: ${hw.description.isEmpty ? '(No detailed instructions provided)' : hw.description}
Student: ${sub.studentName}
Total Snapshots Recorded: ${snapshots.length}

Incremental Git Diff Timeline:
$timeline

Provide a concise, actionable review in Markdown with these sections:
1. **Summary of Progress**: What the student implemented across the snapshots.
2. **Potential Bugs & Issues**: Logic errors, edge cases, non-zero exit codes, or bad practices spotted in the diffs.
3. **Code Quality & Improvements**: Concrete suggestions to make the code cleaner or more efficient.
4. **Suggested Grade (0–100) & Rationale**: A fair score estimate based on completeness and correctness.
''';
  }

  Future<String> _callGemini(String prompt) async {
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent',
    );

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.headers.set('x-goog-api-key', _apiKey);
      req.write(jsonEncode({
        'contents': [
          {
            'parts': [
              {'text': prompt}
            ]
          }
        ],
        'generationConfig': {
          'temperature': 0.3,
          'maxOutputTokens': 1200,
        },
      }));

      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();

      if (res.statusCode != 200) {
        debugPrint('Gemini API error ${res.statusCode}: $body');
        throw Exception('AI service error (${res.statusCode}). Please try again.');
      }

      final json = jsonDecode(body) as Map<String, dynamic>;
      final candidates = json['candidates'] as List?;
      final firstCandidate = (candidates != null && candidates.isNotEmpty)
          ? candidates.first as Map<String, dynamic>?
          : null;
      final content = firstCandidate?['content'] as Map<String, dynamic>?;
      final parts = content?['parts'] as List?;
      final firstPart = (parts != null && parts.isNotEmpty)
          ? parts.first as Map<String, dynamic>?
          : null;
      final text = firstPart?['text'] as String?;

      if (text == null || text.trim().isEmpty) {
        throw Exception('No response generated. Please try again.');
      }
      return text.trim();
    } finally {
      client.close();
    }
  }
}
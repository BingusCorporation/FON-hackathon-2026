import 'dart:convert';
import 'dart:math';

class BugHuntConfig {
  const BugHuntConfig({
    required this.language,
    required this.title,
    required this.symptom,
    required this.targetFile,
    required this.brokenCode,
    required this.culpritLine,
    this.hint = '',
    this.maxAttempts = 5,
  });

  final String language; // 'python' | 'cpp' | 'java' | 'csharp' | 'javascript'
  final String title;
  final String symptom;
  final String targetFile;
  final String brokenCode;
  final int culpritLine; // 1-indexed line number
  final String hint;
  final int maxAttempts;

  Map<String, dynamic> toMap() => {
        'language': language,
        'title': title,
        'symptom': symptom,
        'targetFile': targetFile,
        'brokenCode': brokenCode,
        'culpritLine': culpritLine,
        'hint': hint,
        'maxAttempts': maxAttempts,
      };

  factory BugHuntConfig.fromMap(Map<String, dynamic> map) => BugHuntConfig(
        language: (map['language'] as String? ?? 'python').toLowerCase(),
        title: map['title'] as String? ?? 'Bug Hunt',
        symptom: map['symptom'] as String? ?? '',
        targetFile: map['targetFile'] as String? ?? 'main.py',
        brokenCode: map['brokenCode'] as String? ?? '',
        culpritLine: (map['culpritLine'] as num?)?.toInt() ?? 1,
        hint: map['hint'] as String? ?? '',
        maxAttempts: (map['maxAttempts'] as num?)?.toInt() ?? 5,
      );

  /// Generates the workspace `.codementor/bughunt.json` payload with a hashed answer
  /// so students cannot read the culprit line directly from disk.
  Map<String, dynamic> toWorkspaceManifest() {
    final rng = Random.secure();
    final salt = List.generate(
      16,
      (_) => rng.nextInt(16).toRadixString(16),
    ).join();
    final hash = hashBugHuntAnswer(
      targetFile: targetFile,
      line: culpritLine,
      salt: salt,
    );

    return {
      'enabled': true,
      'language': language,
      'title': title,
      'symptom': symptom,
      'targetFile': targetFile,
      'salt': salt,
      'answerHash': hash,
      'hint': hint,
      'maxAttempts': maxAttempts,
    };
  }

  /// Dual-seed 32-bit FNV-1a hex digest (matches `hashBugHuntAnswer` in TS).
  static String hashBugHuntAnswer({
    required String targetFile,
    required int line,
    required String salt,
  }) {
    final normalized = '${targetFile.trim().toLowerCase()}:$line:$salt';
    final bytes = utf8.encode(normalized);

    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final b in bytes) {
      h1 = ((h1 ^ b) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ b) * 0x01000193) & 0xffffffff;
    }

    return h1.toRadixString(16).padLeft(8, '0') +
        h2.toRadixString(16).padLeft(8, '0');
  }
}

class BugHuntPresets {
  static const List<BugHuntConfig> all = [
    BugHuntConfig(
      language: 'python',
      title: 'The Disappearing Average',
      symptom:
          'average_positive([10, -5, 20, -2, 30]) should print 20.0, but it prints 12.0.',
      targetFile: 'main.py',
      culpritLine: 7,
      hint:
          'Watch which variable increases even when n is negative in the Code Visualizer.',
      brokenCode: 'def average_positive(nums):\n'
          '    total = 0\n'
          '    count = 0\n'
          '    for n in nums:\n'
          '        if n > 0:\n'
          '            total += n\n'
          '        count += 1\n'
          '    return total / count\n'
          '\n'
          'scores = [10, -5, 20, -2, 30]\n'
          'result = average_positive(scores)\n'
          'print("Average:", result)\n',
    ),
    BugHuntConfig(
      language: 'python',
      title: 'The Haunted Copy (Aliasing Trap)',
      symptom:
          'apply_bonus() should return the original scores before the +5 bonus, but both lists change!',
      targetFile: 'main.py',
      culpritLine: 2,
      hint:
          'Look at the Heap arrows in the Code Visualizer right after backup is created.',
      brokenCode: 'def apply_bonus(scores):\n'
          '    backup = scores\n'
          '    for i in range(len(scores)):\n'
          '        scores[i] += 5\n'
          '    return backup\n'
          '\n'
          'original = [70, 80, 90]\n'
          'before = apply_bonus(original)\n'
          'print("Before:", before)\n'
          'print("After: ", original)\n',
    ),
    BugHuntConfig(
      language: 'cpp',
      title: 'The Sub-Zero Maximum',
      symptom:
          'findMax({-12, -4, -9, -20}) should print -4, but it prints 0.',
      targetFile: 'main.cpp',
      culpritLine: 5,
      hint:
          'Check the starting value of `best` before the loop even begins.',
      brokenCode: '#include <iostream>\n'
          '#include <vector>\n'
          '\n'
          'int findMax(const std::vector<int>& arr) {\n'
          '    int best = 0;\n'
          '    for (size_t i = 0; i < arr.size(); ++i) {\n'
          '        if (arr[i] > best) {\n'
          '            best = arr[i];\n'
          '        }\n'
          '    }\n'
          '    return best;\n'
          '}\n'
          '\n'
          'int main() {\n'
          '    std::vector<int> temps = {-12, -4, -9, -20};\n'
          '    int highest = findMax(temps);\n'
          '    std::cout << "Highest: " << highest << std::endl;\n'
          '    return 0;\n'
          '}\n',
    ),
    BugHuntConfig(
      language: 'java',
      title: 'The Zero-Percent Score',
      symptom:
          'percentScore(18, 20) should print 90.0%, but it prints 0.0%.',
      targetFile: 'Main.java',
      culpritLine: 3,
      hint:
          'Step over the division and inspect the value stored in `ratio`.',
      brokenCode: 'public class Main {\n'
          '    static double percentScore(int earned, int total) {\n'
          '        double ratio = earned / total;\n'
          '        return ratio * 100.0;\n'
          '    }\n'
          '\n'
          '    public static void main(String[] args) {\n'
          '        double pct = percentScore(18, 20);\n'
          '        System.out.println("Score: " + pct + "%");\n'
          '    }\n'
          '}\n',
    ),
    BugHuntConfig(
      language: 'csharp',
      title: 'The Price Is Wrong',
      symptom:
          'Should print the cheapest price (12), but it prints 45 instead.',
      targetFile: 'Program.cs',
      culpritLine: 7,
      hint:
          'Watch the `if` condition as the loop checks 19 and 12.',
      brokenCode: 'using System;\n'
          '\n'
          'int[] prices = { 45, 19, 32, 12, 28 };\n'
          'int cheapest = prices[0];\n'
          'for (int i = 1; i < prices.Length; i++)\n'
          '{\n'
          '    if (prices[i] > cheapest)\n'
          '    {\n'
          '        cheapest = prices[i];\n'
          '    }\n'
          '}\n'
          'Console.WriteLine(\$"Cheapest: {cheapest}");\n',
    ),
    BugHuntConfig(
      language: 'javascript',
      title: 'The Runaway Cart Total',
      symptom:
          'sumCart([10, 25, 5]) should print 40, but it prints 10255.',
      targetFile: 'index.js',
      culpritLine: 2,
      hint:
          'Check the type of `total` on the very first step inside sumCart().',
      brokenCode: 'function sumCart(prices) {\n'
          '  let total = "";\n'
          '  for (const price of prices) {\n'
          '    total += price;\n'
          '  }\n'
          '  return total;\n'
          '}\n'
          '\n'
          'const cart = [10, 25, 5];\n'
          'const result = sumCart(cart);\n'
          'console.log("Total:", result);\n',
    ),
  ];

  static List<BugHuntConfig> forLanguage(String language) =>
      all.where((p) => p.language == language.toLowerCase()).toList();
}
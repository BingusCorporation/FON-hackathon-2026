import 'dart:convert';
import 'dart:io';

import 'package:mentorstvo_desktop/models/bug_hunt_config.dart';

class BugHuntScaffolder {
  /// Scaffolds a runnable workspace pre-populated with the mentor's broken code
  /// and writes `.codementor/bughunt.json` for the VS Code extension.
  static Future<File> scaffold({
    required Directory workspaceDir,
    required BugHuntConfig config,
    bool overwriteCode = false,
  }) async {
    await workspaceDir.create(recursive: true);

    // 1. Write the broken starter file
    final codeFile = File('${workspaceDir.path}/${config.targetFile}');
    await codeFile.parent.create(recursive: true);
    if (overwriteCode || !await codeFile.exists()) {
      await codeFile.writeAsString(config.brokenCode);
    }

    // 2. Write language-specific build/debug configs so F5 works out of the box
    await _writeLanguageSupportFiles(workspaceDir, config);

    // 3. Write hidden/hashed Bug Hunt manifest for the VS Code extension
    final metaDir = Directory('${workspaceDir.path}/.codementor');
    await metaDir.create(recursive: true);
    final manifestFile = File('${metaDir.path}/bughunt.json');
    await manifestFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config.toWorkspaceManifest()),
    );

    return codeFile;
  }

  static Future<void> _writeLanguageSupportFiles(
    Directory workspaceDir,
    BugHuntConfig config,
  ) async {
    final vscodeDir = Directory('${workspaceDir.path}/.vscode');
    await vscodeDir.create(recursive: true);

    final launchFile = File('${vscodeDir.path}/launch.json');
    final tasksFile = File('${vscodeDir.path}/tasks.json');

    switch (config.language) {
      case 'python':
        if (!await launchFile.exists()) {
          await launchFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '0.2.0',
              'configurations': [
                {
                  'name': 'Bug Hunt: Python',
                  'type': 'debugpy',
                  'request': 'launch',
                  'program': '\${workspaceFolder}/${config.targetFile}',
                  'console': 'integratedTerminal',
                },
              ],
            }),
          );
        }
        break;

      case 'cpp':
        final exeName = Platform.isWindows ? 'bug_hunt.exe' : 'bug_hunt';
        if (!await tasksFile.exists()) {
          await tasksFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '2.0.0',
              'tasks': [
                {
                  'label': 'Build Bug Hunt (C++)',
                  'type': 'shell',
                  'command': 'g++',
                  'args': [
                    '-g',
                    '-O0',
                    '-std=c++17',
                    '\${workspaceFolder}/${config.targetFile}',
                    '-o',
                    '\${workspaceFolder}/$exeName',
                  ],
                  'group': {'kind': 'build', 'isDefault': true},
                },
              ],
            }),
          );
        }
        if (!await launchFile.exists()) {
          await launchFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '0.2.0',
              'configurations': [
                {
                  'name': 'Bug Hunt: C++',
                  'type': 'cppdbg',
                  'request': 'launch',
                  'program': '\${workspaceFolder}/$exeName',
                  'cwd': '\${workspaceFolder}',
                  'preLaunchTask': 'Build Bug Hunt (C++)',
                  'MIMode': Platform.isMacOS ? 'lldb' : 'gdb',
                },
              ],
            }),
          );
        }
        break;

      case 'java':
        final mainClass = config.targetFile.replaceAll(RegExp(r'\.java$'), '');
        if (!await launchFile.exists()) {
          await launchFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '0.2.0',
              'configurations': [
                {
                  'name': 'Bug Hunt: Java',
                  'type': 'java',
                  'request': 'launch',
                  'mainClass': mainClass,
                },
              ],
            }),
          );
        }
        break;

      case 'csharp':
        final csproj = File('${workspaceDir.path}/BugHunt.csproj');
        if (!await csproj.exists()) {
          await csproj.writeAsString(
            '<Project Sdk="Microsoft.NET.Sdk">\n'
            '  <PropertyGroup>\n'
            '    <OutputType>Exe</OutputType>\n'
            '    <TargetFramework>net8.0</TargetFramework>\n'
            '    <Nullable>enable</Nullable>\n'
            '  </PropertyGroup>\n'
            '</Project>\n',
          );
        }
        if (!await tasksFile.exists()) {
          await tasksFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '2.0.0',
              'tasks': [
                {
                  'label': 'Build Bug Hunt (C#)',
                  'command': 'dotnet',
                  'type': 'process',
                  'args': ['build', '\${workspaceFolder}/BugHunt.csproj'],
                },
              ],
            }),
          );
        }
        if (!await launchFile.exists()) {
          await launchFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '0.2.0',
              'configurations': [
                {
                  'name': 'Bug Hunt: C#',
                  'type': 'coreclr',
                  'request': 'launch',
                  'preLaunchTask': 'Build Bug Hunt (C#)',
                  'program': '\${workspaceFolder}/bin/Debug/net8.0/BugHunt.dll',
                  'cwd': '\${workspaceFolder}',
                },
              ],
            }),
          );
        }
        break;

      case 'javascript':
        if (!await launchFile.exists()) {
          await launchFile.writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'version': '0.2.0',
              'configurations': [
                {
                  'name': 'Bug Hunt: JavaScript',
                  'type': 'node',
                  'request': 'launch',
                  'program': '\${workspaceFolder}/${config.targetFile}',
                },
              ],
            }),
          );
        }
        break;
    }
  }
}
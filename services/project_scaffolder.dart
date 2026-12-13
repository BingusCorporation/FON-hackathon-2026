import 'dart:io';

enum ProjectTemplate {
  blank('Blank Project', 'Empty workspace — start from scratch'),
  cpp('C++', 'main.cpp with standard I/O boilerplate'),
  csharp('C# (.NET)', 'Program.cs + .csproj console app'),
  html('HTML / CSS / JS', 'index.html, style.css, and script.js'),
  python('Python', 'main.py with entry point'),
  javascript('JavaScript (Node)', 'index.js + package.json'),
  java('Java', 'Main.java with main method');

  const ProjectTemplate(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

class ProjectScaffolder {
  /// Writes starter files into [workspaceDir] without overwriting existing files.
  static Future<void> scaffold(
    Directory workspaceDir,
    ProjectTemplate template, {
    String projectName = 'App',
  }) async {
    if (template == ProjectTemplate.blank) return;

    if (!await workspaceDir.exists()) {
      await workspaceDir.create(recursive: true);
    }

    final safeName = projectName
        .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '')
        .trim();
    final appName = safeName.isEmpty ? 'App' : safeName;

    final files = _filesFor(template, appName);

    for (final entry in files.entries) {
      final file = File('${workspaceDir.path}/${entry.key}');
      if (await file.exists()) continue; // Never overwrite student work
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
  }

  static Map<String, String> _filesFor(
    ProjectTemplate template,
    String appName,
  ) {
    return switch (template) {
      ProjectTemplate.blank => const {},

      ProjectTemplate.cpp => {
          'main.cpp': '''
#include <iostream>
using namespace std;

int main() {
    cout << "Hello from $appName!" << endl;
    return 0;
}
''',
        },

      ProjectTemplate.csharp => {
          '$appName.csproj': '''
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net8.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
</Project>
''',
          'Program.cs': '''
using System;

namespace $appName
{
    class Program
    {
        static void Main(string[] args)
        {
            Console.WriteLine("Hello from $appName!");
        }
    }
}
''',
        },

      ProjectTemplate.html => {
          'index.html': '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>$appName</title>
  <link rel="stylesheet" href="style.css" />
</head>
<body>
  <main>
    <h1>$appName</h1>
    <p id="status">Ready to code.</p>
    <button id="actionBtn">Click me</button>
  </main>
  <script src="script.js"></script>
</body>
</html>
''',
          'style.css': '''
* {
  box-sizing: border-box;
  margin: 0;
  padding: 0;
}

body {
  font-family: system-ui, -apple-system, sans-serif;
  display: grid;
  place-items: center;
  min-height: 100vh;
  background: #f5f7fa;
  color: #1f2937;
}

main {
  text-align: center;
  padding: 2rem;
  background: white;
  border-radius: 12px;
  box-shadow: 0 4px 20px rgba(0, 0, 0, 0.08);
}

button {
  margin-top: 1rem;
  padding: 0.6rem 1.2rem;
  border: none;
  border-radius: 8px;
  background: #2563eb;
  color: white;
  cursor: pointer;
}
''',
          'script.js': '''
document.getElementById('actionBtn')?.addEventListener('click', () => {
  const status = document.getElementById('status');
  if (status) {
    status.textContent = 'Button clicked!';
  }
});
''',
        },

      ProjectTemplate.python => {
          'main.py': '''
def main():
    print("Hello from $appName!")


if __name__ == "__main__":
    main()
''',
        },

      ProjectTemplate.javascript => {
          'package.json': '''
{
  "name": "${appName.toLowerCase()}",
  "version": "1.0.0",
  "main": "index.js",
  "scripts": {
    "start": "node index.js"
  }
}
''',
          'index.js': '''
function main() {
  console.log("Hello from $appName!");
}

main();
''',
        },

      ProjectTemplate.java => {
          'Main.java': '''
public class Main {
    public static void main(String[] args) {
        System.out.println("Hello from $appName!");
    }
}
''',
        },
    };
  }
}
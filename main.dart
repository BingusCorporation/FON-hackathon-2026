import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/firebase_options.dart';
import 'package:mentorstvo_desktop/screens/projects_screen.dart';
import 'package:mentorstvo_desktop/screens/login_screen.dart';
import 'package:mentorstvo_desktop/services/firedart_backend.dart';
import 'package:mentorstvo_desktop/widgets/app_chrome.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final backend = FiredartBackend(
    apiKey: DefaultFirebaseOptions.web.apiKey,
    projectId: DefaultFirebaseOptions.web.projectId,
  );

  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(backend)..init(),
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Programentor',
      debugShowCheckedModeBanner: false,
      theme: _programentorTheme,
      builder: (context, child) => ProgramentorBackground(
        child: child ?? const SizedBox.shrink(),
      ),
      home: Consumer<AppState>(
        builder: (_, app, _) {
          if (app.initializing) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return app.user == null
              ? const LoginScreen()
              : const ProjectsScreen();
        },
      ),
    );
  }
}

final _programentorTheme = ThemeData(
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF78AEFF),
          onPrimary: Color(0xFF071426),
          primaryContainer: Color(0xFF1B3455),
          onPrimaryContainer: Color(0xFFDCEAFF),
          secondary: Color(0xFFFFCF68),
          onSecondary: Color(0xFF241A00),
          secondaryContainer: Color(0xFF453719),
          onSecondaryContainer: Color(0xFFFFE9B3),
          surface: Color(0xFF111722),
          onSurface: Color(0xFFE9EFF8),
          surfaceContainerLowest: Color(0xFF0B1018),
          surfaceContainerLow: Color(0xFF111722),
          surfaceContainer: Color(0xFF151D29),
          surfaceContainerHigh: Color(0xFF1B2533),
          surfaceContainerHighest: Color(0xFF222E3E),
          outline: Color(0xFF36465C),
          outlineVariant: Color(0xFF293648),
          error: Color(0xFFFF818A),
          onError: Color(0xFF3B0710),
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: Colors.transparent,
        canvasColor: const Color(0xFF111722),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xE60B111B),
          foregroundColor: Color(0xFFE9EFF8),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xE6111722),
          elevation: 0,
          margin: const EdgeInsets.all(8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0x442E4057)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF0D131D),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF2D3A4D)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF2D3A4D)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF78AEFF), width: 1.5),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFFF818A)),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFFF818A), width: 1.5),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 20, vertical: 15),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            textStyle: const WidgetStatePropertyAll(
              TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.1),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            side: const WidgetStatePropertyAll(
              BorderSide(color: Color(0xFF3A4B63)),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: ButtonStyle(
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: const Color(0xFF78AEFF),
          foregroundColor: const Color(0xFF071426),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        tabBarTheme: const TabBarThemeData(
          labelColor: Color(0xFF9EC4FF),
          unselectedLabelColor: Color(0xFF9AA8BA),
          indicatorColor: Color(0xFF78AEFF),
          dividerColor: Color(0xFF202A38),
        ),
        dividerTheme: const DividerThemeData(
          color: Color(0xFF202A38),
          space: 1,
          thickness: 1,
        ),
        snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: Color(0xFF222E3E),
          contentTextStyle: TextStyle(color: Color(0xFFE9EFF8)),
        ),
      );
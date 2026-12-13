import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:mentorstvo_desktop/app_state.dart';
import 'package:mentorstvo_desktop/models.dart';
import 'package:mentorstvo_desktop/widgets/app_chrome.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  Role _role = Role.student;
  bool _signUp = false;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    final name = _name.text.trim();

    if (email.isEmpty || password.isEmpty || (_signUp && name.isEmpty)) {
      setState(() => _error = 'Please fill in all required fields.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final app = context.read<AppState>();
    try {
      if (_signUp) {
        await app.signUp(
          name: name,
          email: email,
          password: password,
          role: _role,
        );
      } else {
        await app.signIn(email, password);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final form = ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(30),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1B3455),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Icon(
                            Icons.code_rounded,
                            size: 30,
                            color: Color(0xFF9EC4FF),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const ProgramentorWordmark(
                        fontSize: 30,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _signUp
                            ? 'Create your learning space'
                            : 'Welcome back',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: const Color(0xFFB4C0D0)),
                      ),
                      const SizedBox(height: 28),
                      if (_signUp) ...[
                        TextField(
                          controller: _name,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Full Name',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: _email,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _password,
                        obscureText: _obscure,
                        onSubmitted: (_) => _busy ? null : _submit(),
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                      ),
                      if (_signUp) ...[
                        const SizedBox(height: 16),
                        SegmentedButton<Role>(
                          segments: const [
                            ButtonSegment(
                              value: Role.student,
                              icon: Icon(Icons.school_outlined),
                              label: Text('Student'),
                            ),
                            ButtonSegment(
                              value: Role.mentor,
                              icon: Icon(Icons.co_present_outlined),
                              label: Text('Mentor'),
                            ),
                          ],
                          selected: {_role},
                          onSelectionChanged: (s) =>
                              setState(() => _role = s.first),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(_signUp ? 'Create account' : 'Sign in'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                  _signUp = !_signUp;
                                  _error = null;
                                }),
                        child: Text(
                          _signUp
                              ? 'Have an account? Sign in'
                              : 'No account? Sign up',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );

            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: constraints.maxWidth > 900 ? 64 : 24,
                vertical: 32,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: constraints.maxWidth >= 820
                      ? Row(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(right: 48),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0x221E88FF),
                                        borderRadius: BorderRadius.circular(30),
                                        border: Border.all(
                                          color: const Color(0x554A87D1),
                                        ),
                                      ),
                                      child: const Text(
                                        'LEARN  ·  BUILD  ·  GROW',
                                        style: TextStyle(
                                          color: Color(0xFF9EC4FF),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 1.2,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 24),
                                    Text.rich(
                                      TextSpan(
                                        style: Theme.of(context)
                                            .textTheme
                                            .displaySmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                              height: 1.12,
                                              letterSpacing: -1.2,
                                            ),
                                        children: const [
                                          TextSpan(text: 'Build skills.\\n'),
                                          TextSpan(
                                            text: 'Build your future.',
                                            style: TextStyle(
                                              color: Color(0xFFFFCF68),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    const Text(
                                      'A focused space for mentors and students '
                                      'to turn ideas into working code.',
                                      style: TextStyle(
                                        color: Color(0xFFAFBAC9),
                                        fontSize: 16,
                                        height: 1.6,
                                      ),
                                    ),
                                    const SizedBox(height: 28),
                                    const _FeatureLine(
                                      icon: Icons.terminal_rounded,
                                      label: 'Learn by building real projects',
                                    ),
                                    const SizedBox(height: 14),
                                    const _FeatureLine(
                                      icon: Icons.forum_outlined,
                                      label: 'Stay connected with your mentor',
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(width: 420, child: form),
                          ],
                        )
                      : form,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FeatureLine extends StatelessWidget {
  const _FeatureLine({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 19, color: const Color(0xFFFFCF68)),
        const SizedBox(width: 12),
        Text(label, style: const TextStyle(color: Color(0xFFCFD8E5))),
      ],
    );
  }
}
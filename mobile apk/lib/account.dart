import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core.dart';

const _hint = TextStyle(fontSize: 12, color: muted);

class SecretField extends StatefulWidget {
  final String label;
  final TextEditingController controller;
  final bool create;
  final VoidCallback? submit;
  const SecretField(
    this.label,
    this.controller, {
    super.key,
    this.create = false,
    this.submit,
  });
  @override
  State<SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<SecretField> {
  bool hide = true;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      fieldLabel(widget.label),
      const SizedBox(height: 5),
      TextField(
        controller: widget.controller,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: hide,
        autofillHints: [
          widget.create ? AutofillHints.newPassword : AutofillHints.password,
        ],
        onSubmitted: (_) => widget.submit?.call(),
        decoration: InputDecoration(
          hintText: widget.create
              ? 'At least 12 characters'
              : 'Enter your password',
          suffixIconConstraints: const BoxConstraints.tightFor(
            width: 44,
            height: 44,
          ),
          suffixIcon: IconButton(
            tooltip: hide ? 'Show password' : 'Hide password',
            icon: Icon(
              hide ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              color: muted,
            ),
            onPressed: () => setState(() => hide = !hide),
          ),
        ),
      ),
    ],
  );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginState();
}

class _LoginState extends State<LoginScreen> {
  final email = TextEditingController(), pw = TextEditingController();
  bool setup = false, busy = false, online = false, probing = false;
  String error = '';
  int request = 0;
  @override
  void initState() {
    super.initState();
    probe();
  }

  @override
  void dispose() {
    email.dispose();
    pw.dispose();
    super.dispose();
  }

  Future<void> probe() async {
    if (probing || busy) return;
    final id = ++request;
    setState(() {
      error = '';
      online = false;
      setup = false;
      probing = true;
    });
    try {
      final s = await api.get('session').timeout(clinicStartupTimeout);
      if (s is! Json || (s['setup'] is! bool && s['user'] is! Json)) {
        throw ApiError('Check the clinic server address.');
      }
      if (!mounted || id != request) return;
      if (api.hasSession) {
        final user = s['user'];
        if (user is Json &&
            user['email'] is String &&
            (user['email'] as String).isNotEmpty) {
          // Only expose the dashboard after the server accepts the token
          // and the profile has loaded for the same clinic.
          final profile = await api.get('profile');
          if (!mounted || id != request) return;
          api.profile = profile;
          api.email = user['email'];
          navigator.currentState!.pushNamedAndRemoveUntil('/', (_) => false);
          return;
        }
        await api.clearSession();
        if (!mounted || id != request) return;
      }
      setState(() {
        setup = s['setup'] == true;
        online = true;
      });
    } on TimeoutException {
      if (!mounted || id != request) return;
      api.restartTransport();
      error =
          'The clinic server did not respond. Check your connection and retry.';
    } catch (e) {
      if (!mounted || id != request) return;
      error = e is ApiError && const {502, 503, 504}.contains(e.status)
          ? 'The clinic server may still be starting. Try again shortly.'
          : '$e';
    } finally {
      if (mounted && id == request) setState(() => probing = false);
    }
  }

  Future<void> login() async {
    if (busy || probing) return;
    if (!online) {
      final attempt = request + 1;
      await probe();
      if (!mounted ||
          attempt != request ||
          !online ||
          probing ||
          busy ||
          api.email.isNotEmpty)
        return;
    }
    final address = email.text.trim();
    if (!address.contains('@') ||
        pw.text.isEmpty ||
        setup && pw.text.length < 12) {
      setState(
        () => error = setup
            ? 'Enter an email and password of at least 12 characters.'
            : 'Enter your email ID and password.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final user = await api.post(setup ? 'setup' : 'login', {
        'email': address,
        'password': pw.text,
      });
      if (!mounted) return;
      pw.clear();
      final profile = await api.get('profile');
      if (!mounted) return;
      api.profile = profile;
      api.email = user['email'];
      if (api.sessionSaveFailed) {
        toast(
          'Signed in for this app session only. Your phone could not save the session.',
        );
      }
      TextInput.finishAutofillContext();
      Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '$e';
        });
        if (api.hasSession) {
          online = false;
          setup = false;
        }
      }
    }
  }

  Future<void> configure() async {
    final url = await sheet<String>(
      context,
      'Clinic connection',
      const ConnectionEditor(),
    );
    if (url == null || !mounted) return;
    // Invalidate the old probe immediately, even if it completes during save.
    ++request;
    setState(() {
      busy = true;
      probing = false;
      online = false;
      error = '';
    });
    try {
      if (url != api.origin) {
        await Native.setAddress(url);
        if (!mounted) return;
        api.reset();
        api.origin = url;
      } else {
        api.restartTransport();
      }
      pw.clear();
    } catch (e) {
      if (mounted) setState(() => error = 'Could not save the connection. $e');
      return;
    } finally {
      if (mounted) setState(() => busy = false);
    }
    await probe();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (ctx, size) => SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (size.maxHeight - 24).clamp(0, double.infinity),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (MediaQuery.viewInsetsOf(context).bottom < 80)
                        Stack(
                          children: [
                            ClipRRect(
                              borderRadius: corners,
                              child: Image.asset(
                                'assets/morning.png',
                                height: !online && error.isNotEmpty
                                    ? 72
                                    : (size.maxHeight * .20).clamp(110, 166),
                                width: double.infinity,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              left: 12,
                              top: 10,
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(5, 3, 10, 3),
                                decoration: const BoxDecoration(
                                  color: Color(0xf5fafffd),
                                  borderRadius: corners,
                                ),
                                child: Row(
                                  children: [
                                    Image.asset(
                                      'assets/niva.png',
                                      width: 25,
                                      height: 25,
                                    ),
                                    const SizedBox(width: 5),
                                    const Text(
                                      'Niva',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -1,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 19, 20, 8),
                        child: AutofillGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (api.hasSession) ...[
                                const Text(
                                  'Opening your clinic',
                                  style: TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                if (probing || busy)
                                  const LinearProgressIndicator(),
                              ] else ...[
                                Text(
                                  setup
                                      ? 'Create your account'
                                      : 'Welcome back',
                                  style: const TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -1,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  setup
                                      ? 'Set up secure access to your clinic.'
                                      : 'Sign in to manage your patients and follow-ups.',
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 17),
                                fieldLabel('Email ID'),
                                const SizedBox(height: 5),
                                TextField(
                                  controller: email,
                                  keyboardType: TextInputType.emailAddress,
                                  autocorrect: false,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [AutofillHints.username],
                                  decoration: const InputDecoration(
                                    hintText: 'doctor@clinic.com',
                                  ),
                                ),
                                const SizedBox(height: 13),
                                SecretField(
                                  'Password',
                                  pw,
                                  create: setup,
                                  submit: login,
                                ),
                              ],
                              if (error.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: errorBox(error),
                                ),
                              if (!online && !busy && error.isNotEmpty)
                                TextButton.icon(
                                  onPressed: probe,
                                  icon: const Icon(Icons.refresh, size: 17),
                                  label: const Text('Retry connection'),
                                ),
                              if (probing && api.origin.startsWith('https://'))
                                const Padding(
                                  padding: EdgeInsets.only(top: 10),
                                  child: Text(
                                    'The clinic server may take up to 90 seconds to start.',
                                    style: _hint,
                                  ),
                                ),
                              if (!api.hasSession) ...[
                                const SizedBox(height: 15),
                                FilledButton(
                                  onPressed: busy || probing ? null : login,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          probing
                                              ? 'Connecting…'
                                              : setup
                                              ? 'Create account'
                                              : 'Sign in',
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      if (busy || probing)
                                        const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      else
                                        const Icon(
                                          Icons.arrow_forward,
                                          size: 18,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 4),
                              TextButton.icon(
                                onPressed: busy ? null : configure,
                                icon: Icon(
                                  online
                                      ? Icons.lock_outline
                                      : Icons.settings_ethernet,
                                  size: 16,
                                  color: muted,
                                ),
                                label: Text(
                                  online
                                      ? 'Secure doctor sign-in · Connection'
                                      : 'Set up clinic connection',
                                  style: _hint,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              if (!api.origin.startsWith('http://127.0.0.1:'))
                                Text(
                                  api.origin,
                                  style: _hint,
                                  textAlign: TextAlign.center,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class ConnectionEditor extends StatefulWidget {
  const ConnectionEditor({super.key});
  @override
  State<ConnectionEditor> createState() => _ConnectionState();
}

class _ConnectionState extends State<ConnectionEditor> {
  final server = TextEditingController(text: api.origin);
  String error = '';
  void select(String address) {
    FocusScope.of(context).unfocus();
    setState(() {
      server.text = address;
      error = '';
    });
  }

  @override
  void dispose() {
    server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Use your clinic’s trusted HTTPS address. For a USB connection, connect this phone to the clinic PC and run Connect Phone.ps1 on the PC.',
      ),
      const SizedBox(height: 14),
      fieldLabel('Clinic server'),
      const SizedBox(height: 6),
      TextField(
        controller: server,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: const InputDecoration(
          hintText: 'https://clinic.example.in',
        ),
      ),
      if (error != '') errorBox(error),
      const SizedBox(height: 12),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 6,
        runSpacing: 6,
        children: [
          if (api.clinicOrigin != null)
            TextButton(
              onPressed: () => select(api.clinicOrigin!),
              child: const Text('Use clinic server'),
            ),
          TextButton(
            onPressed: () => select(usbOrigin),
            child: const Text('Use USB'),
          ),
          FilledButton(
            onPressed: () {
              try {
                Navigator.pop(context, parseOrigin(server.text));
              } catch (e) {
                setState(() => error = '$e');
              }
            },
            child: const Text('Save connection'),
          ),
        ],
      ),
    ],
  );
}

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});
  @override
  State<AccountScreen> createState() => _AccountState();
}

class _AccountState extends State<AccountScreen> {
  final name = TextEditingController(text: api.profile['clinicName']),
      wa = TextEditingController(text: api.profile['whatsappNumber']);
  final old = TextEditingController(), next = TextEditingController();
  bool busy = false;
  String profileError = '', accountError = '';
  Uint8List? replacement;
  bool remove = false;
  @override
  void dispose() {
    for (final c in [name, wa, old, next]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> logo() async {
    setState(() {
      busy = true;
      profileError = '';
    });
    try {
      final selected = await Native.pick();
      if (selected.isEmpty) return;
      final f = selected.first;
      if (f.bytes.length > 2 * 1024 * 1024)
        throw ApiError('Choose a logo up to 2 MB.');
      final bytes = await Native.resize(f.bytes, 384, png: true);
      if (mounted)
        setState(() {
          replacement = bytes;
          remove = false;
        });
    } catch (e) {
      if (mounted) setState(() => profileError = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void discard() {
    name.text = api.profile['clinicName'] ?? '';
    wa.text = api.profile['whatsappNumber'] ?? '';
    setState(() {
      remove = false;
      replacement = null;
      profileError = '';
    });
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      profileError = '';
    });
    try {
      api.profile = await api.saveProfile({
        'clinicName': name.text.trim(),
        'whatsappNumber': wa.text.trim(),
        'version': '${api.profile['version']}',
        if (remove) 'removeLogo': 'true',
      }, replacement);
      profileChanged.value++;
      if (mounted) {
        discard();
        toast('Profile saved');
      }
    } catch (e) {
      if (mounted) setState(() => profileError = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> update() async {
    if (old.text.isEmpty || next.text.length < 12) {
      setState(
        () => accountError =
            'Enter the current password and a new password of at least 12 characters.',
      );
      return;
    }
    setState(() {
      busy = true;
      accountError = '';
    });
    try {
      await api.put('account', {
        'password': old.text,
        'newPassword': next.text,
      });
      if (mounted) {
        old.clear();
        next.clear();
        toast('Password updated');
      }
    } catch (e) {
      if (mounted) setState(() => accountError = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> logout() async {
    setState(() => busy = true);
    try {
      await api.logout();
    } on ApiError catch (e) {
      toast(e.message);
    }
    navigator.currentState?.pushNamedAndRemoveUntil('/login', (_) => false);
  }

  Widget heading(IconData icon, String title) => Row(
    children: [
      Icon(icon, size: 18),
      const SizedBox(width: 7),
      Text(title, style: Theme.of(context).textTheme.titleMedium),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final saved = api.profile['logo'] ?? '';
    final image = remove
        ? null
        : replacement ??
              (saved == '' ? null : base64Decode(saved.split(',').last));
    final changed =
        remove ||
        replacement != null ||
        name.text != (api.profile['clinicName'] ?? '') ||
        wa.text != (api.profile['whatsappNumber'] ?? '');
    const gap = SizedBox(height: 10), space = SizedBox(height: 5);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Profile', style: Theme.of(context).textTheme.titleLarge),
            OutlinedButton.icon(
              onPressed: busy ? null : logout,
              icon: const Icon(Icons.logout, size: 17),
              label: const Text('Logout'),
            ),
          ],
        ),
        gap,
        panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(Icons.business_outlined, 'Clinic details'),
              gap,
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  border: Border.all(color: line),
                  color: paper,
                  borderRadius: corners,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: line),
                        borderRadius: corners,
                      ),
                      child: image == null
                          ? const Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 26,
                            )
                          : ClipRRect(
                              borderRadius: corners,
                              child: Image.memory(image, fit: BoxFit.contain),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          fieldLabel('Clinic logo'),
                          space,
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: busy ? null : logo,
                                icon: const Icon(Icons.upload, size: 16),
                                label: Text(
                                  image == null
                                      ? 'Upload logo'
                                      : 'Replace logo',
                                ),
                              ),
                              if (image != null)
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                          remove = saved != '';
                                          replacement = null;
                                        }),
                                  child: const Text(
                                    'Remove logo',
                                    style: TextStyle(color: Colors.red),
                                  ),
                                ),
                            ],
                          ),
                          space,
                          const Text(
                            'PNG, JPEG or WebP · Up to 2 MB',
                            style: _hint,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              gap,
              fieldLabel('Clinic name'),
              space,
              TextField(
                enabled: !busy,
                controller: name,
                onChanged: (_) => setState(() {}),
                inputFormatters: [LengthLimitingTextInputFormatter(100)],
                decoration: const InputDecoration(
                  hintText: 'Enter clinic name',
                ),
              ),
              space,
              const Text(
                'The name and logo appear in the portal header after sign-in.',
                style: _hint,
              ),
              gap,
              fieldLabel('Clinic WhatsApp number'),
              space,
              TextField(
                enabled: !busy,
                controller: wa,
                onChanged: (_) => setState(() {}),
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(hintText: '+91 9876543210'),
              ),
              space,
              const Text(
                'Used for replies in follow-up drafts. Enter 10 digits for India or include the country code.',
                style: _hint,
              ),
              if (profileError != '') errorBox(profileError),
              gap,
              Wrap(
                spacing: 5,
                children: [
                  FilledButton.icon(
                    onPressed: !busy && changed ? save : null,
                    icon: const Icon(Icons.check, size: 17),
                    label: const Text('Save profile'),
                  ),
                  if (changed)
                    TextButton(
                      onPressed: busy ? null : discard,
                      child: const Text('Discard changes'),
                    ),
                ],
              ),
            ],
          ),
        ),
        gap,
        panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading(Icons.verified_user_outlined, 'Account access'),
              gap,
              fieldLabel('Email ID'),
              space,
              TextFormField(
                readOnly: true,
                initialValue: api.email,
                decoration: const InputDecoration(fillColor: paper),
              ),
              gap,
              SecretField('Current password', old),
              gap,
              SecretField('New password', next, create: true),
              gap,
              const Text(
                'Changing your password signs out other devices. Sessions expire after 8 hours.',
                style: _hint,
              ),
              if (accountError != '') errorBox(accountError),
              gap,
              OutlinedButton(
                onPressed: busy ? null : update,
                child: const Text('Change password'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

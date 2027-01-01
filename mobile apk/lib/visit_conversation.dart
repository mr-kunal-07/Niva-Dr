part of 'visits.dart';

// This transcript stays separate from the four visit fields and their autosave.
class _Conversation extends StatefulWidget {
  const _Conversation(
    this.patient,
    this.language,
    this.original,
    this.visitedOn,
    this.followUp,
  );
  final Json patient;
  final String language, visitedOn, followUp;
  final Map<String, String> original;
  @override
  State<_Conversation> createState() => _ConversationState();
}

enum _Stage { idle, opening, recording, stopping, formatting }

enum _ReportSource {
  clinic('Niva clinic server'),
  gemini('Gemini');

  const _ReportSource(this.label);
  final String label;

  static _ReportSource? parse(Json settings) {
    if (settings['enabled'] != true) return null;
    // Older clinic servers only format locally and have no external flag.
    return switch ((settings['provider'], settings['external'])) {
      ('Niva clinic server', false || null) => clinic,
      ('Gemini', true) => gemini,
      _ => null,
    };
  }
}

class _ConversationState extends State<_Conversation>
    with WidgetsBindingObserver {
  static int _nextId = 0;
  static const _maxText = 32000;
  final transcript = TextEditingController();
  final watch = Stopwatch();
  Timer? timer, deadline;
  int? session;
  late String language = widget.language == 'hi' ? 'hi' : 'en';
  String prefix = '', error = '';
  bool checking = true;
  _ReportSource? source;
  String? approvedTranscript;
  bool get external => source == _ReportSource.gemini;
  bool get authorised => !external || approvedTranscript == transcript.text;
  _Stage stage = _Stage.idle;
  bool get idle => stage == _Stage.idle;
  bool get active => stage == _Stage.recording;
  String get text => transcript.text.trim();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    check();
  }

  Future<void> check() async {
    setState(() {
      checking = true;
      source = null;
      approvedTranscript = null;
    });
    try {
      final Json settings = await api.get('consultation-assistant');
      if (mounted) source = _ReportSource.parse(settings);
    } catch (_) {
      // The manual editor always works without a configured service.
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    if (active) {
      stop();
    } else if (stage == _Stage.opening &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      finish('Recording interrupted. Start again.', cancel: true);
    }
  }

  void release({required bool cancel}) {
    final id = session;
    session = null;
    timer?.cancel();
    deadline?.cancel();
    watch.stop();
    if (id == null) return;
    Native.detachLive(id);
    if (cancel) unawaited(Native.cancelLive(id).catchError((_) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    release(cancel: true);
    transcript.dispose();
    super.dispose();
  }

  void finish(String message, {bool cancel = false}) {
    release(cancel: cancel);
    setState(() {
      stage = _Stage.idle;
      error = message;
      prefix = '';
    });
  }

  void timeout(int id) {
    deadline?.cancel();
    deadline = Timer(const Duration(seconds: 30), () {
      if (id == session)
        finish(
          'TinyASR timed out. Check the transcript for missing words.',
          cancel: true,
        );
    });
  }

  Future<void> start() async {
    if (!idle || transcript.text.length >= _maxText) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (!await confirm(
          context,
          'Record both voices?',
          'Confirm that you and the patient agree to recording. TinyASR uses one microphone on this phone. It cannot identify speakers. Audio stays on the phone.',
          action: 'Agree and record',
        ) ||
        !mounted ||
        !idle)
      return;
    final id = --_nextId;
    session = id;
    prefix = text;
    setState(() {
      error = '';
      approvedTranscript = null;
      stage = _Stage.opening;
    });
    timeout(id);
    try {
      final ok = await Native.startLive(
        id,
        language == 'hi' ? 'hi-IN' : 'en-IN',
        (type, part, _) => event(id, type, part),
        conversation: true,
      );
      if (session != id) return;
      if (!ok)
        finish(
          'TinyASR unavailable. Type or paste a transcript instead.',
          cancel: true,
        );
    } catch (e) {
      if (session == id)
        finish(
          e is ApiError
              ? e.message
              : 'Could not start TinyASR. Check microphone permission.',
          cancel: true,
        );
    }
  }

  void listening(int id) {
    stage = _Stage.recording;
    deadline?.cancel();
    watch
      ..reset()
      ..start();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (session != id || !active) return;
      if (watch.elapsed.inSeconds >= 900) {
        stop();
      } else {
        setState(() {});
      }
    });
    setState(() {});
  }

  void event(int id, String type, String part) {
    if (session != id || !mounted) return;
    if (stage == _Stage.opening && (type == 'ready' || type == 'partial'))
      listening(id);
    switch (type) {
      case 'partial':
      case 'final':
        // Each event describes the whole run. Replace the preview while
        // retaining all prior, possibly edited recordings.
        final segment = part.trim();
        if (segment.isNotEmpty) {
          final value = [if (prefix.isNotEmpty) prefix, segment].join('\n');
          transcript.value = TextEditingValue(
            text: value,
            selection: TextSelection.collapsed(offset: value.length),
          );
          setState(() {});
          if (active && type == 'partial' && value.length >= _maxText) stop();
        }
        if (type == 'final')
          finish(
            segment.isEmpty
                ? (text == prefix
                      ? 'No speech detected. Try again closer to the microphone.'
                      : 'Could not confirm the last words. Review the preview carefully.')
                : '',
          );
      case 'end':
        if (stage != _Stage.stopping) stopping(id);
      case 'error':
        finish(
          part.trim().isEmpty
              ? 'TinyASR was interrupted. Check the transcript.'
              : part,
        );
    }
  }

  void stopping(int id) {
    timer?.cancel();
    watch.stop();
    timeout(id);
    setState(() => stage = _Stage.stopping);
  }

  Future<void> stop() async {
    final id = session;
    if (id == null || !active) return;
    stopping(id);
    try {
      await Native.stopLive(id);
    } catch (_) {
      if (session == id)
        finish(
          'Recording was interrupted. Check the transcript.',
          cancel: true,
        );
    }
  }

  Future<void> close() async {
    if (active) {
      await stop();
      return;
    }
    if (stage == _Stage.opening || stage == _Stage.stopping) {
      finish('Recording cancelled. Review any partial text.', cancel: true);
      return;
    }
    if (!idle) return;
    if (text.isNotEmpty &&
        !await confirm(
          context,
          'Discard conversation?',
          'The transcript will be lost. Existing visit fields will stay unchanged.',
          action: 'Discard',
          danger: true,
        ))
      return;
    if (mounted) Navigator.pop(context);
  }

  Future<void> review({required bool generate}) async {
    final originalText = text;
    if (!idle || originalText.isEmpty || transcript.text.length > _maxText)
      return;
    FocusManager.instance.primaryFocus?.unfocus();
    Json? result;
    final provider = generate ? source : null;
    if (generate) {
      if (provider == null || !authorised || checking) return;
      setState(() {
        error = '';
        approvedTranscript = null;
        stage = _Stage.formatting;
      });
      try {
        final Json response = await api.post('consultation-assistant', {
          'consent': true,
          'transcript': originalText,
          if (provider == _ReportSource.gemini) 'geminiConsent': true,
        });
        if (!mounted) return;
        // Only legacy clinic results can omit provider information.
        if (originalText != text ||
            (response['provider'] ?? _ReportSource.clinic.label) !=
                provider.label) {
          throw const FormatException('Report source changed');
        }
        if (![
              'complaint',
              'advice',
              'notes',
            ].every((k) => response[k] is String) ||
            !['medicines', 'warnings'].every(
              (k) =>
                  response[k] is List &&
                  (response[k] as List).every((v) => v is String),
            )) {
          throw const FormatException('Invalid template');
        }
        result = response;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          error = e is ApiError && e.status == 409
              ? 'The report service changed. Check the provider and permissions before trying again.'
              : 'Could not generate the report with ${provider.label}. Check the transcript and try again or fill the template manually.';
        });
        if (e is FormatException ||
            (e is ApiError && const [400, 403, 409, 412].contains(e.status))) {
          unawaited(check());
        }
        return;
      } finally {
        if (mounted) setState(() => stage = _Stage.idle);
      }
    }
    if (!mounted) return;
    final approved = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => _ReviewTemplate(
          widget.patient,
          widget.original,
          originalText,
          result,
          widget.visitedOn,
          widget.followUp,
          provider,
        ),
      ),
    );
    if (mounted && approved != null) Navigator.pop(context, approved);
  }

  @override
  Widget build(BuildContext context) {
    final seconds = watch.elapsed.inSeconds;
    final clock =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    final count = transcript.text.length;
    final canReview = idle && text.isNotEmpty && count <= _maxText;
    return PopScope<Map<String, String>>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              _heading(
                'Consultation',
                stage == _Stage.formatting ? null : close,
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${widget.patient['name']} · ${patientID(widget.patient['number'])}',
                        style: _label,
                      ),
                      _gap,
                      const Text(
                        'Place the phone between you. Speak one at a time. TinyASR captures both voices on this phone without identifying speakers.',
                        style: _small,
                      ),
                      _gap,
                      _drop(
                        language,
                        const {'en': 'English (IN)', 'hi': 'हिन्दी'},
                        idle ? (v) => setState(() => language = v) : null,
                        'Conversation language',
                      ),
                      _gap,
                      if (idle)
                        FilledButton.icon(
                          onPressed: count >= _maxText ? null : start,
                          icon: const Icon(Icons.mic_none, size: 19),
                          label: Text(
                            text.isEmpty
                                ? 'Start recording'
                                : 'Continue recording',
                          ),
                        )
                      else if (active)
                        FilledButton.icon(
                          style: destructiveAction,
                          onPressed: stop,
                          icon: const Icon(Icons.stop, size: 19),
                          label: Text('Stop recording  ·  $clock'),
                        )
                      else if (stage != _Stage.formatting)
                        OutlinedButton(
                          onPressed: close,
                          child: Text(
                            stage == _Stage.opening
                                ? 'Opening microphone… Cancel'
                                : 'Finishing recording… Cancel',
                          ),
                        ),
                      const SizedBox(height: 6),
                      const Text(
                        'Up to 15 minutes per recording. The transcript is discarded when you leave.',
                        style: _small,
                      ),
                      if (error.isNotEmpty) errorBox(error),
                      _gap,
                      Row(
                        children: [
                          Expanded(
                            child: fieldLabel('Conversation transcript'),
                          ),
                          Text('$count / 32,000', style: _small),
                        ],
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: transcript,
                        readOnly: !idle,
                        enableSuggestions: false,
                        enableIMEPersonalizedLearning: false,
                        autocorrect: false,
                        minLines: 5,
                        maxLines: 9,
                        onChanged: (_) => setState(() {
                          error = '';
                          approvedTranscript = null;
                        }),
                        decoration: const InputDecoration(
                          hintText: 'Record, type or paste the conversation',
                          hintMaxLines: 2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        count > _maxText
                            ? 'Shorten the transcript to 32,000 characters before continuing.'
                            : 'Check the words and remove identifying details. Use a new line per speaker or topic. Add “Doctor:” or “Patient:” where needed.',
                        style: _small.copyWith(
                          color: count > _maxText ? danger : muted,
                        ),
                      ),
                      _gap,
                      if (source != null) ...[
                        if (external)
                          CheckboxListTile(
                            key: const ValueKey('gemini-consent'),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: authorised,
                            onChanged: canReview
                                ? (v) => setState(() {
                                    approvedTranscript = v == true
                                        ? transcript.text
                                        : null;
                                  })
                                : null,
                            title: const Text(
                              'The patient agrees to send this full transcript through Niva to Google Gemini. Audio stays on this phone.',
                              style: _label,
                            ),
                          )
                        else
                          const Text(
                            'The Niva clinic server organises the transcript using rules. Audio stays on this phone.',
                            style: _small,
                          ),
                        _gap,
                        FilledButton.icon(
                          key: const ValueKey('generate-report'),
                          onPressed: canReview && authorised
                              ? () => review(generate: true)
                              : null,
                          icon: const Icon(Icons.article_outlined, size: 18),
                          label: Text(
                            stage == _Stage.formatting
                                ? 'Generating report…'
                                : 'Generate report',
                          ),
                        ),
                      ] else if (!checking) ...[
                        const Text(
                          'Report generation is unavailable. You can still fill the template on this phone.',
                          style: _small,
                        ),
                        TextButton(
                          onPressed: idle ? check : null,
                          child: const Text('Check again'),
                        ),
                      ] else
                        const Text(
                          'Checking report availability…',
                          style: _small,
                        ),
                      TextButton(
                        onPressed: canReview
                            ? () => review(generate: false)
                            : null,
                        child: const Text('Fill template manually'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewTemplate extends StatefulWidget {
  const _ReviewTemplate(
    this.patient,
    this.original,
    this.source,
    this.result,
    this.visitedOn,
    this.followUp,
    this.provider,
  );
  final Json patient;
  final Map<String, String> original;
  final String source, visitedOn, followUp;
  final _ReportSource? provider;
  final Json? result;
  @override
  State<_ReviewTemplate> createState() => _ReviewTemplateState();
}

class _ReviewTemplateState extends State<_ReviewTemplate> {
  final fields = <String, TextEditingController>{};
  late final transcript = TextEditingController(text: widget.source);
  bool verified = false, edited = false;
  String error = '', selectionHint = '';

  @override
  void initState() {
    super.initState();
    for (final key in _clinical.keys) {
      final String proposed = key == 'treatment'
          ? (widget.result?['medicines'] as List?)?.join('\n') ?? ''
          : widget.result?[key] ?? '';
      final old = widget.original[key]!;
      final merged = [old, if (old.trim() != proposed.trim()) proposed]
          .where((value) => value.trim().isNotEmpty)
          .join(key == 'complaint' ? ' · ' : '\n');
      fields[key] = TextEditingController(text: merged);
    }
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    transcript.dispose();
    super.dispose();
  }

  void change() {
    setState(() {
      verified = false;
      edited = true;
      error = '';
      selectionHint = '';
    });
  }

  Future<void> close() async {
    if (edited &&
        !await confirm(
          context,
          'Discard template edits?',
          'Your transcript will remain available for corrections.',
          action: 'Discard edits',
          danger: true,
        ))
      return;
    if (mounted) Navigator.pop(context);
  }

  Future<void> useSelection() async {
    final selection = transcript.selection;
    final excerpt = selection.isValid
        ? selection.textInside(transcript.text).trim()
        : '';
    if (excerpt.isEmpty) {
      setState(() => selectionHint = 'Select words in the transcript first.');
      return;
    }
    final key = await sheet<String>(
      context,
      'Add selected words',
      Builder(
        builder: (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              excerpt,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: _small,
            ),
            for (final field in _clinical.entries)
              TextButton(
                onPressed: () => Navigator.pop(ctx, field.key),
                child: Text(field.value),
              ),
          ],
        ),
      ),
    );
    if (key == null || !mounted) return;
    final ctrl = fields[key]!;
    ctrl.text = [
      if (ctrl.text.isNotEmpty) ctrl.text,
      excerpt,
    ].join(key == 'complaint' ? ' · ' : '\n');
    change();
  }

  void apply() {
    if (!verified) return;
    final entries = fields.map((key, ctrl) => MapEntry(key, ctrl.text.trim()));
    if (entries.values.every((v) => v.isEmpty)) {
      setState(() => error = 'Enter the visit details before applying.');
    } else if (entries.values.any((v) => v.length > 4000)) {
      setState(() => error = 'Shorten each field to 4,000 characters or less.');
    } else {
      Navigator.pop(context, entries);
    }
  }

  Widget field(int index, String key) {
    final ctrl = fields[key]!, count = fields[key]!.text.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '0$index',
              style: _small.copyWith(
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
            _space,
            Expanded(
              child: fieldLabel(
                key == 'notes' ? 'Clinical notes · private' : _clinical[key]!,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        TextField(
          key: ValueKey('review-$key'),
          controller: ctrl,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          autocorrect: false,
          minLines: key == 'complaint' ? 1 : 2,
          maxLines: 8,
          onChanged: (_) => change(),
          decoration: InputDecoration(
            hintText: switch (key) {
              'complaint' => 'Confirmed reason for visit',
              'treatment' => 'Doctor’s final medicines and directions',
              'advice' => 'Confirmed instructions and precautions',
              _ => 'Private notes · excluded from PDF',
            },
            hintMaxLines: 2,
            errorText: count > 4000 ? '$count / 4,000 characters' : null,
          ),
        ),
        _gap,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final warnings = List<String>.from(widget.result?['warnings'] ?? []);
    final p = widget.patient;
    final name = (api.profile['clinicName'] as String? ?? '').trim();
    final source = switch (widget.provider) {
      _ReportSource.gemini => 'Draft from Google Gemini',
      _ReportSource.clinic => 'Draft from Niva clinic server',
      null => 'Manual draft',
    };
    const keys = ['complaint', 'treatment', 'advice', 'notes'];
    return PopScope<Map<String, String>>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              _heading('Consultation report', close),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: const BoxDecoration(
                          color: accentTint,
                          borderRadius: corners,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              name.isEmpty ? 'Clinic' : name,
                              style: _label.copyWith(color: accent),
                            ),
                            const SizedBox(height: 4),
                            Text(p['name'], style: _title),
                            Text(
                              '${patientID(p['number'])}   ·   Visit ${date(widget.visitedOn)}',
                              style: _small,
                            ),
                            if (widget.followUp.isNotEmpty)
                              Text(
                                'Follow-up ${date(widget.followUp)}',
                                style: _small,
                              ),
                            const Divider(height: 16),
                            Row(
                              children: [
                                const Icon(
                                  Icons.edit_note,
                                  size: 18,
                                  color: accent,
                                ),
                                _space,
                                Expanded(
                                  child: Text(
                                    source,
                                    style: _small.copyWith(
                                      color: ink,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      _gap,
                      if ((p['allergies'] ?? '') != '')
                        errorBox('Allergies · ${p['allergies']}'),
                      const Text(
                        'Compare the draft with the transcript. Check who spoke and keep only the doctor’s final instructions.',
                        style: _small,
                      ),
                      if (warnings.isNotEmpty) ...[
                        _gap,
                        errorBox(warnings.map((w) => '• $w').join('\n')),
                      ],
                      _gap,
                      ExpansionTile(
                        title: const Text(
                          'Compare with transcript',
                          style: _label,
                        ),
                        dense: true,
                        tilePadding: const EdgeInsets.symmetric(horizontal: 10),
                        childrenPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                        ),
                        collapsedBackgroundColor: paper,
                        backgroundColor: paper,
                        shape: const RoundedRectangleBorder(
                          borderRadius: corners,
                        ),
                        collapsedShape: const RoundedRectangleBorder(
                          borderRadius: corners,
                        ),
                        children: [
                          TextField(
                            controller: transcript,
                            readOnly: true,
                            minLines: 2,
                            maxLines: 5,
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextFieldTapRegion(
                              child: TextButton.icon(
                                onPressed: useSelection,
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Use selected text'),
                              ),
                            ),
                          ),
                          if (selectionHint.isNotEmpty) errorBox(selectionHint),
                        ],
                      ),
                      _gap,
                      if (widget.original.values.any((t) => t.isNotEmpty)) ...[
                        Text(
                          widget.original['treatment']!.trim().isNotEmpty
                              ? 'Existing medicines are included. Remove duplicates and any stopped or changed instructions.'
                              : 'Existing visit text is included. Remove duplicates before applying.',
                          style: _small,
                        ),
                        _gap,
                      ],
                      for (final (i, key) in keys.indexed) field(i + 1, key),
                      const Text(
                        'The report includes the reason for the visit. The prescription only lists medicines, advice and the follow-up date set on the visit form. Both exclude private notes.',
                        style: _small,
                      ),
                      CheckboxListTile(
                        value: verified,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          'I verified the patient, allergies, wording, medicines, doses, frequency, duration and precautions.',
                          style: _label,
                        ),
                        onChanged: (v) => setState(() => verified = v == true),
                      ),
                      if (error.isNotEmpty) errorBox(error),
                      FilledButton(
                        onPressed: verified ? apply : null,
                        child: const Text('Apply reviewed fields'),
                      ),
                      TextButton(
                        onPressed: close,
                        child: const Text('Back to transcript'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

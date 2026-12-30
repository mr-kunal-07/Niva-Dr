part of 'followups.dart';

const _actions = {
  'new': 'Schedule reminder',
  'retry': 'Retry reminder',
  'cancel': 'Cancel reminder',
  'reschedule': 'Reschedule',
};

Future<void> scheduleReminder(
  BuildContext context,
  Json patient,
  String day,
) async {
  try {
    final queue = await api.get('reminders?patientId=${patient['id']}&limit=1');
    if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
      await _showEditor(context, queue['channels'], patient: patient, day: day);
    }
  } catch (e) {
    toast('Unable to open reminder. $e');
  }
}

Future<bool> _showEditor(
  BuildContext context,
  Json channels, {
  Json? patient,
  Json? item,
  String kind = 'new',
  String day = '',
  VoidCallback? onConsent,
}) async {
  final result = await sheet<String>(
    context,
    _actions[kind]!,
    _ReminderEditor(
      patient: patient,
      channels: channels,
      day: day,
      kind: kind,
      item: item,
      onConsent: onConsent,
    ),
  );
  if (context.mounted && result == 'add') await go(context, '/patients/new');
  return result == 'saved' || result == 'add';
}

class _ReminderEditor extends StatefulWidget {
  const _ReminderEditor({
    required this.patient,
    required this.item,
    required this.channels,
    required this.kind,
    required this.day,
    this.onConsent,
  });
  final Json? patient, item;
  final Json channels;
  final String kind, day;
  final VoidCallback? onConsent;
  @override
  State<_ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends State<_ReminderEditor> {
  final search = TextEditingController();
  List<Json>? options;
  Timer? delay;
  int request = 0;
  bool busy = false;
  String error = '', searchError = '';
  Json? get item => widget.item;
  late Json? patient = widget.patient;
  late String when =
      item?['followUp'] ?? (widget.day.isEmpty ? today(2) : widget.day);
  late String sendDay, sendTime;
  String? selected;
  String get channel =>
      item?['channel'] ??
      selected ??
      (patient?['whatsappConsent'] == true ? 'whatsapp' : 'sms');
  bool get cancelling => widget.kind == 'cancel';
  bool _permitted(String key) => item != null
      ? item!['channel'] == key
      : patient?['${key}Consent'] == true;

  @override
  void initState() {
    super.initState();
    final due = _initialDue();
    sendDay = due.substring(0, 10);
    sendTime = due.substring(11, 16);
    if (patient == null && item == null) _find();
  }

  String _initialDue() {
    if (item != null && widget.kind == 'reschedule') {
      return DateTime.parse(
        item!['dueAt'],
      ).toUtc().add(const Duration(minutes: 330)).toIso8601String();
    }
    if (widget.day.isEmpty) return '${today(1)}T10:00';
    if (when.compareTo(today(1)) > 0) {
      final day = DateTime.parse(
        '${when}T00:00Z',
      ).subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
      return '${day}T10:00';
    }
    if (when == today(1)) return '${when}T09:00';
    return istNow().add(const Duration(minutes: 5)).toIso8601String();
  }

  @override
  void dispose() {
    delay?.cancel();
    search.dispose();
    super.dispose();
  }

  void _query(String _) {
    delay?.cancel();
    ++request;
    setState(() {
      options = null;
      searchError = '';
    });
    delay = Timer(const Duration(milliseconds: 300), _find);
  }

  Future<void> _find() async {
    final ticket = ++request;
    try {
      final result = await api.get(
        'patients?limit=5&q=${Uri.encodeQueryComponent(search.text.trim())}',
      );
      if (mounted && ticket == request)
        setState(() {
          options = rows(result['patients']);
          searchError = '';
        });
    } catch (e) {
      if (mounted && ticket == request) setState(() => searchError = '$e');
    }
  }

  void _choose(Json? value) {
    FocusScope.of(context).unfocus();
    setState(() {
      patient = value;
      error = '';
      selected = null;
    });
    if (value == null) _find();
  }

  Future<void> _consent() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      // Always load the complete record for PUT, including legacy history fields.
      final path = 'patients/${patient!['id']}';
      final Json current = (await api.get(path))['patient'];
      if (!mounted) return;
      if (await manageConsent(context, current)) {
        widget.onConsent?.call();
        if (mounted) patient = (await api.get(path))['patient'];
      } else {
        patient = current;
      }
      selected = null;
    } catch (e) {
      error = '$e';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _time() async {
    final parts = sendTime.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(parts[0]),
        minute: int.parse(parts[1]),
      ),
      helpText: 'Send time (IST)',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (!mounted || picked == null) return;
    setState(
      () => sendTime =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}',
    );
  }

  Future<void> _save() async {
    if (busy) return;
    final stamp = '${sendDay}T$sendTime:00+05:30';
    if (!cancelling) {
      final due = DateTime.tryParse(stamp);
      if (when.isEmpty || when.compareTo(today()) < 0) {
        setState(() => error = 'Choose today or a later follow-up date.');
        return;
      }
      if (sendDay.isEmpty || due == null || !due.isAfter(DateTime.now())) {
        setState(() => error = 'Choose a future send date and time in IST.');
        return;
      }
      if (sendDay.compareTo(when) > 0) {
        setState(
          () => error = 'Send the reminder on or before the follow-up date.',
        );
        return;
      }
      if (!_permitted(channel)) return;
    }
    final times = {'followUp': when, 'dueAt': stamp};
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (item != null) {
        await api.patch('reminders/${item!['id']}', {
          'action': widget.kind,
          if (!cancelling) ...times,
        });
      } else {
        await api.post('reminders', {
          ...times,
          'patientId': patient!['id'],
          'channel': channel,
        });
      }
      if (!mounted) return;
      Navigator.pop(context, 'saved');
      toast(cancelling ? 'Reminder cancelled' : 'Reminder scheduled');
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = '$e';
        });
    }
  }

  Widget _directory() => patientColumn([
    patientSearch(search, _query),
    if (searchError != '')
      patientRetry(searchError, _find)
    else if (options == null)
      patientLoading()
    else if (options!.isEmpty)
      emptyState(
        Icons.person_search_outlined,
        'No patients found',
        'Try a different name, mobile or patient ID.',
        action: patientButton(
          'Add patient',
          () => Navigator.pop(context, 'add'),
          icon: Icons.add,
        ),
      )
    else
      for (final p in options!) ...[
        patientIdentity(
          p,
          details: '${patientID(p['number'])} · ${p['phone']}',
          onTap: () => _choose(p),
        ),
        patientLine,
      ],
  ]);
  @override
  Widget build(BuildContext context) {
    if (item == null && patient == null) return _directory();
    final p =
        patient ??
        {
          'id': item!['patientId'],
          'name': item!['patientName'],
          'number': item!['number'],
        };
    final consent = _permitted('sms') || _permitted('whatsapp');
    return PopScope(
      canPop: !busy,
      child: AbsorbPointer(
        absorbing: busy,
        child: patientColumn([
          Row(
            children: [
              Expanded(
                child: patientIdentity(
                  p,
                  details: [
                    patientID(p['number']),
                    if (p['phone'] != null) p['phone'],
                  ].join(' · '),
                ),
              ),
              if (item == null && widget.patient == null)
                patientButton('Change', () => _choose(null), plain: true),
            ],
          ),
          if (cancelling)
            Text(
              'Cancel this ${_channels[channel]} reminder for the follow-up on ${date(item!['followUp'])}?',
              style: patientSubtle,
            )
          else if (!consent)
            patientNotice(
              'Consent is required before sending reminders.',
              extra: patientButton('Manage consent', _consent, plain: true),
            )
          else ...[
            fieldLabel('Channel'),
            patientButtons([
              for (final entry in _channels.entries)
                patientButton(
                  entry.value,
                  _permitted(entry.key)
                      ? () => setState(() => selected = entry.key)
                      : null,
                  primary: entry.key == channel,
                  icon: entry.key == channel
                      ? Icons.check
                      : Icons.chat_bubble_outline,
                ),
            ]),
            if (item == null && (!_permitted('sms') || !_permitted('whatsapp')))
              const Text(
                'Only consented channels are available.',
                style: patientSmall,
              ),
            dateField(
              'Follow-up date',
              when,
              (value) => setState(() => when = value),
              min: today(),
            ),
            dateField(
              'Send date (IST)',
              sendDay,
              (value) => setState(() => sendDay = value),
              min: today(),
              max: when.compareTo(today()) < 0 ? null : when,
            ),
            fieldLabel('Send time (IST)'),
            OutlinedButton(
              onPressed: _time,
              child: Row(
                children: [
                  Expanded(child: Text(sendTime, style: patientLabel)),
                  const Icon(Icons.schedule, size: 18, color: muted),
                ],
              ),
            ),
            if (widget.channels[channel] != true)
              patientNotice(
                '${_channels[channel]} delivery is off. This reminder will stay queued until delivery is enabled. Past follow-up dates will be skipped.',
              ),
          ],
          if (error != '') errorBox(error),
          patientButtons([
            patientButton(
              cancelling ? 'Keep reminder' : 'Close',
              busy ? null : () => Navigator.pop(context),
            ),
            if (consent || cancelling)
              patientButton(
                busy ? 'Saving…' : _actions[widget.kind]!,
                busy ? null : _save,
                primary: !cancelling,
                danger: cancelling,
              ),
          ]),
        ]),
      ),
    );
  }
}

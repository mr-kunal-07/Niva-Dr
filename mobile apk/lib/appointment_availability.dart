part of 'appointments.dart';

class _ShareLink extends StatefulWidget {
  const _ShareLink(this.token);
  final String token;
  @override
  State<_ShareLink> createState() => _ShareLinkState();
}

class _ShareLinkState extends State<_ShareLink> {
  bool _copied = false;
  String get _url => '${api.origin}/book/${widget.token}';
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      SelectableText(_url, style: const TextStyle(fontSize: 13, color: green)),
      Wrap(
        spacing: 6,
        runSpacing: 5,
        children: [
          OutlinedButton.icon(
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: _url));
                if (mounted) setState(() => _copied = true);
              } catch (_) {
                toast('Select and copy the booking link manually.');
              }
            },
            icon: Icon(_copied ? Icons.check : Icons.copy, size: 16),
            label: Text(_copied ? 'Copied' : 'Copy'),
          ),
          OutlinedButton.icon(
            onPressed: () => go(context, '/book/${widget.token}'),
            icon: const Icon(Icons.visibility_outlined, size: 16),
            label: const Text('Preview'),
          ),
          TextButton.icon(
            onPressed: () => external(_url),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open in browser'),
          ),
        ],
      ),
      const Text(
        'Patients can reserve available slots up to 90 days ahead.',
        style: _detail,
      ),
      if (!api.origin.startsWith('https://'))
        _notice(
          'This local link needs the clinic connection. Set up an HTTPS clinic address before sharing it with patients.',
        ),
    ],
  );
}

class _Availability extends StatefulWidget {
  final Json settings;
  const _Availability(this.settings);
  @override
  State<_Availability> createState() => _AvailabilityState();
}

class _AvailabilityState extends State<_Availability> {
  // Clone deeply so unsaved hours never leak back into the calendar.
  late final Json _model = jsonDecode(jsonEncode(widget.settings));
  late final _minutes = TextEditingController(
    text: _model['duration'].toString(),
  );
  final _form = GlobalKey<FormState>();
  String _block = '', _error = '';
  bool _rotate = false, _saving = false, _dirty = false;
  List<Json> get _days => rows(_model['days']);
  List get _blocked => _model['blocked'];
  late bool _doctorExpanded = _days.any((d) => d['doctorStart'] != null);
  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  void _edit(VoidCallback change) {
    setState(() {
      _dirty = true;
      _error = '';
      change();
    });
  }

  Future<void> _close() async {
    if (_saving) return;
    if ((_dirty || _block.isNotEmpty) &&
        !await confirm(
          context,
          'Discard changes?',
          'Your changes to availability will be lost.',
          action: 'Discard',
          danger: true,
        ))
      return;
    if (mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _saving) return;
    if (_block.isNotEmpty) {
      setState(
        () => _error = 'Add or clear the unavailable date before saving.',
      );
      return;
    }
    final duration = int.tryParse(_minutes.text) ?? 0;
    int minute(String t) =>
        int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));
    for (int i = 0; i < _days.length; i++) {
      final d = _days[i];
      if (d['open'] != true) continue;
      final start = minute(d['start']), end = minute(d['end']);
      if (end <= start || end - start < duration) {
        setState(
          () => _error =
              '${_weekdays[i]} must allow at least one full consultation. Check opening and closing times.',
        );
        return;
      }
      if (d['doctorStart'] != null) {
        final a = minute(d['doctorStart']), b = minute(d['doctorEnd']);
        if (a < start || b > end || b - a < duration) {
          setState(
            () => _error =
                '${_weekdays[i]} doctor hours must fit inside clinic hours and allow a full consultation.',
          );
          return;
        }
      }
    }
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final saved = await api.put('appointments/settings', {
        ..._model,
        'duration': duration,
        'rotate': _rotate,
      });
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString();
          _saving = false;
        });
    }
  }

  Future<void> _time(int index, String key) async {
    final value = _days[index][key] as String;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(value.substring(0, 2)),
        minute: int.parse(value.substring(3)),
      ),
    );
    if (!mounted || t == null) return;
    _edit(
      () => _model['days'][index][key] =
          '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}',
    );
  }

  Widget _clock(int i, String key, String name) => Semantics(
    label: '${_weekdays[i]} $name',
    child: OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      onPressed: () => _time(i, key),
      child: Row(
        spacing: 4,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _buttonText(appointmentTime(_days[i][key])),
            ),
          ),
          const Icon(Icons.schedule, size: 16),
        ],
      ),
    ),
  );
  Widget _check(String label, bool state, ValueChanged<bool> change) {
    return InkWell(
      onTap: () => change(!state),
      child: Row(
        children: [
          Checkbox(
            value: state,
            onChanged: (value) => change(value == true),
            activeColor: green,
            visualDensity: VisualDensity.compact,
          ),
          Expanded(child: Text(label, style: _strong.copyWith(fontSize: 13))),
        ],
      ),
    );
  }

  Widget _hours(int i, {bool doctor = false}) {
    final d = _days[i];
    final enabled = doctor ? d['doctorStart'] != null : d['open'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _divider,
        Row(
          children: [
            Expanded(
              child: _check(
                _weekdays[i],
                enabled,
                (v) => _edit(() {
                  final row = _model['days'][i];
                  if (doctor && v) {
                    row['doctorStart'] = row['start'];
                    row['doctorEnd'] = row['end'];
                  } else {
                    if (!doctor) {
                      row['open'] = v;
                      if (v &&
                          ((row['start'] ?? '').isEmpty ||
                              (row['end'] ?? '').isEmpty)) {
                        row['start'] = '09:00';
                        row['end'] = '17:00';
                      }
                    }
                    row.remove('doctorStart');
                    row.remove('doctorEnd');
                  }
                }),
              ),
            ),
            if (!enabled)
              Text(doctor ? 'Clinic hours' : 'Closed', style: _detail),
          ],
        ),
        if (enabled)
          Row(
            spacing: 7,
            children: [
              Expanded(
                child: _clock(
                  i,
                  doctor ? 'doctorStart' : 'start',
                  doctor ? 'doctor starts' : 'opens',
                ),
              ),
              Expanded(
                child: _clock(
                  i,
                  doctor ? 'doctorEnd' : 'end',
                  doctor ? 'doctor ends' : 'closes',
                ),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return _Editor(
      title: 'Doctor availability',
      busy: _saving,
      close: _close,
      error: _error,
      formKey: _form,
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: _saving ? null : _close,
            child: const Text('Close'),
          ),
          Flexible(
            child: FilledButton(
              onPressed: _saving || !_dirty ? null : _save,
              child: _buttonText(_saving ? 'Saving…' : 'Save availability'),
            ),
          ),
        ],
      ),
      children: [
        Row(
          spacing: 8,
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Clinic hours', style: _strong),
                  Text('India time (IST)', style: _detail),
                ],
              ),
            ),
            Expanded(
              child: Column(
                spacing: 4,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  fieldLabel('Consultation (minutes)'),
                  TextFormField(
                    controller: _minutes,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(hintText: '5–180'),
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ],
                    onChanged: (_) => _edit(() {}),
                    validator: (s) {
                      final v = int.tryParse(s ?? '') ?? 0;
                      return v < 5 || v > 180 ? 'Use 5–180 minutes.' : null;
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        for (int i = 0; i < 7; i++) _hours(i),
        _divider,
        InkWell(
          onTap: () => setState(() => _doctorExpanded = !_doctorExpanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const Expanded(child: Text('Doctor hours', style: _strong)),
                Icon(
                  _doctorExpanded ? Icons.expand_less : Icons.expand_more,
                  color: green,
                ),
              ],
            ),
          ),
        ),
        if (_doctorExpanded) ...[
          const Text(
            'The doctor is available throughout clinic hours by default. Select a day to set a shorter appointment window.',
            style: _detail,
          ),
          for (int i = 0; i < 7; i++)
            if (_days[i]['open'] == true) _hours(i, doctor: true),
        ],
        _divider,
        dateField(
          'Holiday or unavailable date',
          _block,
          (v) => setState(() {
            _block = v;
            _error = '';
          }),
          min: today(),
          clearable: true,
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          children: [
            if (_block.isNotEmpty)
              TextButton(
                onPressed: () => setState(() {
                  _block = '';
                  _error = '';
                }),
                child: const Text('Clear date'),
              ),
            OutlinedButton(
              onPressed:
                  _block.isEmpty ||
                      _blocked.contains(_block) ||
                      _blocked.length >= 365
                  ? null
                  : () => _edit(() {
                      _blocked.add(_block);
                      _blocked.sort();
                      _block = '';
                    }),
              child: const Text('Block date'),
            ),
          ],
        ),
        if (_blocked.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final d in _blocked)
                InputChip(
                  label: Text(date(d)),
                  onDeleted: () => _edit(() => _blocked.remove(d)),
                  deleteButtonTooltipMessage: 'Remove ${date(d)}',
                ),
            ],
          ),
        _divider,
        _check(
          'Allow patient self-booking',
          _model['enabled'],
          (value) => _edit(() => _model['enabled'] = value),
        ),
        if (_model['enabled'] == true) ...[
          if ((_model['token'] ?? '').isNotEmpty && !_rotate) ...[
            _ShareLink(_model['token']),
            TextButton.icon(
              onPressed: () => _edit(() => _rotate = true),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xffb02f29),
              ),
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Replace booking link'),
            ),
          ] else
            _notice(
              '${_rotate ? 'Saving will invalidate the previous link. ' : ''}Save availability to generate a booking link, then open Booking link to copy it.',
            ),
        ] else if (widget.settings['enabled'] == true)
          _notice('Saving will invalidate your current booking link.'),
      ],
    );
  }
}

part of 'appointments.dart';

enum _Mode {
  booking('Book appointment'),
  walkIn('Register walk-in'),
  detail('Appointment details'),
  move('Reschedule appointment'),
  cancel('Cancel appointment'),
  link('Link patient'),
  confirmed('Booking details');

  const _Mode(this.title);
  final String title;
}

const _whatsapp = {
  'disabled': 'Automatic WhatsApp confirmation is off.',
  'skipped':
      'No automated message was sent. Check the patient’s contact and consent.',
  'failed': 'The provider rejected the WhatsApp confirmation.',
  'unknown':
      'WhatsApp delivery is uncertain. Check the provider log before sending again.',
  'accepted': 'The WhatsApp provider accepted the confirmation.',
  'delivered': 'WhatsApp confirmation delivered.',
};

class _Booking extends StatefulWidget {
  const _Booking({
    required this.start,
    required this.updated,
    this.item,
    this.person,
    this.walkIn = false,
  });
  final String start;
  final Json? item, person;
  final bool walkIn;
  final ValueChanged<Json> updated;
  @override
  State<_Booking> createState() => _BookingState();
}

class _BookingState extends State<_Booking> {
  late Json? _item = widget.item, _personChosen = widget.person;
  late _Mode _mode = _item != null
      ? _Mode.detail
      : widget.walkIn
      ? _Mode.walkIn
      : _Mode.booking;
  late String _status = _item?['status'] ?? 'scheduled';
  late String _day = _initialDay;
  String _time = '', _error = '', _reason = '';
  final _scroll = ScrollController();
  int _revision = 0;
  bool _saving = false;
  String get _initialDay =>
      widget.start.compareTo(today()) < 0 ||
          widget.start.compareTo(today(365)) > 0
      ? today()
      : widget.start;
  bool get _calendar => _mode == _Mode.booking || _mode == _Mode.move;
  bool get _valid =>
      _isDay(_day) &&
      _day.compareTo(today()) >= 0 &&
      _day.compareTo(today(365)) <= 0;
  bool get _needsPatient =>
      _personChosen == null && (_item == null || _mode == _Mode.link);
  bool get _ended => _terminal.contains(_item?['status']);
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _switch(_Mode mode) {
    _top();
    setState(() {
      _mode = mode;
      _error = '';
      _time = '';
      _personChosen = null;
      _status = _item?['status'] ?? 'scheduled';
      _day = _initialDay;
    });
  }

  void _close() {
    if (_saving) return;
    if (_item != null && _mode != _Mode.detail && _mode != _Mode.confirmed) {
      _switch(_Mode.detail);
    } else {
      Navigator.pop(context);
    }
  }

  void _select(Json? patient) {
    _top();
    setState(() {
      _personChosen = patient;
      _time = '';
      _reason = '';
      _error = '';
    });
  }

  Future<void> _register() async {
    if (_mode == _Mode.link) {
      final record = await go(context, '/patients/new?linkBooking=1');
      if (mounted && record is Json) _select(record);
      return;
    }
    Navigator.pop(
      context,
      _mode == _Mode.walkIn
          ? '/patients/new?walkin=1'
          : '/patients/new?appointment=1',
    );
  }

  Future<void> _consult() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final result = await _startVisit(_item!);
      if (!mounted) return;
      widget.updated(result);
      Navigator.pop(context, '/patients/${result['patientId']}?visit=1');
    } catch (e) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = e.toString();
        });
    }
  }

  bool get _canSave {
    if (_saving || _needsPatient || _mode == _Mode.confirmed) return false;
    if (_calendar &&
        (!_valid ||
            _time.isEmpty ||
            (_item?['date'] == _day && _item?['time'] == _time)))
      return false;
    if (_mode == _Mode.detail && _item?['status'] == _status) return false;
    return true;
  }

  Future<void> _submit() async {
    if (!_canSave) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final current = _item;
      final payload = <String, dynamic>{
        if (current != null) 'version': current['version'],
        if (_mode == _Mode.link || current == null)
          'patientId': _personChosen!['id'],
        if (current == null) 'reason': _reason.trim(),
        if (_mode == _Mode.walkIn) 'walkIn': true,
        if (_calendar) ...{'date': _day, 'time': _time},
        if (_mode == _Mode.cancel || _mode == _Mode.detail)
          'status': _mode == _Mode.cancel ? 'cancelled' : _status,
      };
      final result =
          (current == null
                  ? await api.post('appointments', payload)
                  : await api.patch('appointments/${current['id']}', payload))
              as Json;
      if (!mounted) return;
      widget.updated(result);
      if (_calendar || _mode == _Mode.walkIn) {
        _top();
        setState(() {
          _item = result;
          _mode = _Mode.confirmed;
          _saving = false;
        });
      } else {
        toast(
          _mode == _Mode.link
              ? 'Patient linked'
              : _mode == _Mode.cancel
              ? 'Appointment cancelled'
              : 'Status updated',
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString();
          _saving = false;
          if (_calendar) {
            _time = '';
            _revision++;
          }
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _item;
    final chosen = _personChosen;
    return _Editor(
      title: _mode.title,
      scroll: _scroll,
      busy: _saving,
      error: _error,
      close: _close,
      footer: _footer(),
      children: _needsPatient
          ? [
              if (_mode == _Mode.link) ...[
                _person(current!),
                _notice(
                  "Confirm the patient's identity before linking this booking. A phone number can be shared.",
                ),
              ],
              _FindPatient(select: _select, register: _register),
            ]
          : _mode == _Mode.confirmed
          ? [
              Text(current!['name'], style: _strong),
              _confirmed(current),
              if (_whatsapp.containsKey(current['confirmation']))
                Text(_whatsapp[current['confirmation']]!, style: _detail),
              if (current['whatsappConsent'] == true &&
                  current['source'] != 'walk_in' &&
                  const {
                    'disabled',
                    'failed',
                  }.contains(current['confirmation']))
                OutlinedButton.icon(
                  onPressed: () {
                    final digits = (current['phone'] as String).replaceAll(
                      RegExp(r'\D'),
                      '',
                    );
                    final message = Uri.encodeComponent(
                      "Your appointment is confirmed for ${date(current['date'])} at ${appointmentTime(current['time'])} IST.",
                    );
                    external('https://wa.me/$digits?text=$message');
                  },
                  icon: const Icon(Icons.chat_bubble_outline, size: 17),
                  label: const Text('WhatsApp draft'),
                ),
            ]
          : [
              if (current != null) ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _person(current),
                    AppointmentBadge(current['status']),
                  ],
                ),
                Text(
                  "${date(current['date'])} · ${appointmentTime(current['time'])} IST · ${current['duration']} min",
                ),
                if ((current['reason'] ?? '').isNotEmpty)
                  Text(current['reason']),
                if (_mode == _Mode.detail) ..._details(current),
                if (_mode == _Mode.cancel)
                  _notice('Cancel this appointment? This cannot be undone.'),
              ],
              if (chosen != null)
                Row(
                  children: [
                    Expanded(
                      child: _person(
                        chosen,
                        prefix: _mode == _Mode.link ? 'Link to ' : '',
                      ),
                    ),
                    TextButton(
                      onPressed: () => _select(null),
                      child: const Text('Change'),
                    ),
                  ],
                ),
              if (_mode == _Mode.walkIn)
                const Text(
                  "The patient will join today's waiting queue immediately, including outside regular clinic hours.",
                ),
              if (_calendar) ...[
                dateField(
                  'Appointment date',
                  _day,
                  (v) {
                    if (_day != v)
                      setState(() {
                        _day = v;
                        _time = '';
                        _error = '';
                      });
                  },
                  min: today(),
                  max: today(365),
                ),
                if (_valid)
                  _Slots(
                    key: ValueKey('slots-$_revision'),
                    path:
                        'appointments/slots?date=$_day${current != null ? '&exclude=${current['id']}' : ''}',
                    time: _time,
                    choose: (t) => setState(() => _time = t),
                  )
                else
                  const Text(
                    'Select a date within the next 365 days.',
                    style: _detail,
                  ),
              ],
              if (current == null)
                Column(
                  key: const ValueKey('reason'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    fieldLabel('Reason for appointment'),
                    TextFormField(
                      minLines: 2,
                      maxLines: 3,
                      maxLength: 500,
                      initialValue: _reason,
                      onChanged: (value) => _reason = value,
                      decoration: const InputDecoration(counterText: ''),
                    ),
                  ],
                ),
            ],
    );
  }

  List<Widget> _details(Json a) {
    final linked = (a['patientId'] ?? '').isNotEmpty;
    return [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          OutlinedButton.icon(
            onPressed: () => external('tel:${a['phone']}'),
            icon: const Icon(Icons.call_outlined, size: 18),
            label: const Text('Call'),
          ),
          if (linked)
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.pop(context, '/patients/${a['patientId']}'),
              icon: const Icon(Icons.person_outline, size: 18),
              label: const Text('View patient'),
            )
          else if (!_ended)
            OutlinedButton.icon(
              onPressed: () => _switch(_Mode.link),
              icon: const Icon(Icons.link, size: 18),
              label: const Text('Link patient'),
            ),
        ],
      ),
      if (_canStart(a))
        FilledButton.icon(
          onPressed: _status == a['status'] ? _consult : null,
          icon: const Icon(Icons.medical_services_outlined, size: 18),
          label: Text(_startLabel(a)),
        ),
      if (!_ended) ...[
        if ((a['date'] as String).compareTo(today()) <= 0) ...[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              fieldLabel('Appointment status'),
              _statusFilter(
                _status,
                (status) => setState(() => _status = status),
              ),
            ],
          ),
          if (_terminal.contains(_status))
            const Text(
              'This closes the appointment. You cannot change its status again.',
              style: _detail,
            ),
        ],
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 5,
          children: [
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xffb02f29),
              ),
              onPressed: () => _switch(_Mode.cancel),
              icon: const Icon(Icons.delete_outline, size: 17),
              label: const Text('Cancel appointment'),
            ),
            if (a['status'] != 'in_consultation')
              OutlinedButton(
                onPressed: () => _switch(_Mode.move),
                child: const Text('Reschedule'),
              ),
          ],
        ),
      ],
    ];
  }

  Widget? _footer() {
    if (_mode == _Mode.confirmed)
      return FilledButton(onPressed: _close, child: const Text('Done'));
    if (_needsPatient && _mode != _Mode.link) return null;
    final back = _item != null && _mode != _Mode.detail;
    final canEdit =
        _mode != _Mode.detail ||
        (!_ended && (_item!['date'] as String).compareTo(today()) <= 0);
    final title = switch (_mode) {
      _Mode.cancel => 'Confirm cancellation',
      _Mode.link => 'Confirm link',
      _Mode.move => 'Save changes',
      _Mode.detail => 'Save status',
      _Mode.walkIn => 'Add to queue',
      _ => 'Confirm booking',
    };
    return Row(
      spacing: 8,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        OutlinedButton(
          onPressed: _saving ? null : _close,
          child: Text(back ? 'Back' : 'Close'),
        ),
        if (canEdit && !_needsPatient)
          Flexible(
            child: FilledButton(
              style: _mode == _Mode.cancel
                  ? FilledButton.styleFrom(
                      backgroundColor: const Color(0xffb02f29),
                    )
                  : null,
              onPressed: _canSave ? _submit : null,
              child: _buttonText(_saving ? 'Saving…' : title),
            ),
          ),
      ],
    );
  }
}

class _FindPatient extends StatefulWidget {
  const _FindPatient({required this.select, required this.register});
  final ValueChanged<Json> select;
  final VoidCallback register;
  @override
  State<_FindPatient> createState() => _FindPatientState();
}

class _FindPatientState extends State<_FindPatient> {
  String _search = '', _error = '';
  int _revision = 0;
  List<Json>? _list;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    try {
      final value = await api.get(
        'patients?limit=6&q=${Uri.encodeQueryComponent(_search.trim())}',
      );
      if (mounted && revision == _revision)
        setState(() {
          _list = rows(value['patients']);
          _error = '';
        });
    } catch (e) {
      if (mounted && revision == _revision)
        setState(() => _error = e.toString());
    }
  }

  void _change(String value) {
    _timer?.cancel();
    setState(() {
      _search = value;
      _list = null;
      _revision++;
      _error = '';
    });
    _timer = Timer(const Duration(milliseconds: 200), _load);
  }

  @override
  Widget build(BuildContext context) => Column(
    spacing: 8,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        onChanged: _change,
        maxLength: 120,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search, size: 19),
          counterText: '',
          hintText: 'Search name, mobile or patient ID',
        ),
      ),
      if (_error.isNotEmpty)
        _retry(_error, _load)
      else if (_list == null)
        _waiting
      else if (_list!.isEmpty)
        const Text('No matching patient.')
      else
        for (final person in _list!)
          InkWell(
            onTap: () => widget.select(person),
            child: Container(
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: line)),
              ),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(child: _person(person)),
                  const Icon(Icons.chevron_right, color: muted, size: 19),
                ],
              ),
            ),
          ),
      OutlinedButton.icon(
        onPressed: widget.register,
        icon: const Icon(Icons.person_add_alt_outlined, size: 18),
        label: const Text('Register new patient'),
      ),
    ],
  );
}

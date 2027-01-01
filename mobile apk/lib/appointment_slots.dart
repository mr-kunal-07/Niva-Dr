part of 'appointments.dart';

const _parts = ['Morning', 'Afternoon', 'Evening'];
String _part(String slot) => slot.compareTo('12:00') < 0
    ? _parts[0]
    : slot.compareTo('17:00') < 0
    ? _parts[1]
    : _parts[2];

class _Slots extends StatefulWidget {
  const _Slots({
    required this.path,
    required this.time,
    required this.choose,
    this.clinicName,
    super.key,
  });
  final String path, time;
  final ValueChanged<String> choose;
  final ValueChanged<String>? clinicName;
  @override
  State<_Slots> createState() => _SlotsState();
}

class _SlotsState extends State<_Slots> {
  List<String>? _times;
  int _duration = 0, _request = 0;
  bool _expand = false;
  String _partShown = '', _error = '';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_Slots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.path != oldWidget.path) _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _times = null;
      _error = '';
      _expand = false;
    });
    try {
      final value = await api.get(widget.path);
      if (!mounted || request != _request) return;
      final times = List<String>.from(value['slots'] ?? []);
      setState(() {
        _duration = value['duration'];
        _times = times;
        if (times.isNotEmpty)
          _partShown = _part(
            times.contains(widget.time) ? widget.time : times.first,
          );
      });
      widget.clinicName?.call(value['clinicName'] ?? '');
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error.isNotEmpty) return _retry(_error, _load);
    if (_times == null) return _waiting;
    if (_times!.isEmpty)
      return _notice('No times available. Try another date.');
    final groups = _parts
        .where((group) => _times!.any((t) => _part(t) == group))
        .toList();
    final slots = _times!.where((t) => _part(t) == _partShown).toList();
    final selectedBelowFold = slots.indexOf(widget.time) >= 6;
    final visible = _expand || selectedBelowFold
        ? slots
        : slots.take(6).toList();
    return Column(
      spacing: 6,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Text('Available times', style: _strong)),
            Text('$_duration min · IST', style: _detail),
          ],
        ),
        _segments(groups, _partShown, (part) {
          if (part == _partShown) return;
          setState(() {
            _partShown = part;
            _expand = false;
          });
          widget.choose('');
        }),
        for (int start = 0; start < visible.length; start += 3)
          Row(
            spacing: 6,
            children: [
              for (int i = start; i < start + 3; i++)
                Expanded(
                  child: i < visible.length
                      ? _time(visible[i])
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        if (slots.length > 6)
          TextButton(
            onPressed: selectedBelowFold
                ? null
                : () => setState(() => _expand = !_expand),
            child: Text(
              selectedBelowFold
                  ? 'Selected ${appointmentTime(widget.time)}'
                  : _expand
                  ? 'Show fewer times'
                  : 'Show more times (${slots.length - 6})',
            ),
          ),
      ],
    );
  }

  Widget _time(String slot) {
    final checked = widget.time == slot;
    return Semantics(
      selected: checked,
      child: OutlinedButton(
        onPressed: () => widget.choose(slot),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          backgroundColor: checked ? accentTint : null,
          foregroundColor: checked ? accent : ink,
          side: BorderSide(color: checked ? accent : line),
        ),
        child: _buttonText(appointmentTime(slot)),
      ),
    );
  }
}

class PublicBookingScreen extends StatefulWidget {
  const PublicBookingScreen({super.key, required this.token});
  final String token;
  @override
  State<PublicBookingScreen> createState() => _PublicBookingScreenState();
}

class _PublicBookingScreenState extends State<PublicBookingScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _phone = TextEditingController();
  String _day = today(), _time = '', _clinic = '', _error = '';
  Json? _confirmedBooking;
  bool _saving = false;
  int _revision = 0;
  String get _path =>
      'book/${RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(widget.token) ? widget.token : 'invalid'}';
  bool get _valid =>
      _isDay(_day) &&
      _day.compareTo(today()) >= 0 &&
      _day.compareTo(today(90)) <= 0;
  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  String _digits(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    return digits.startsWith('91') && digits.length == 12
        ? digits.substring(2)
        : digits;
  }

  Future<void> _submit() async {
    if (_saving || !_valid || _time.isEmpty || !_form.currentState!.validate())
      return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final response = await api.post(_path, {
        'date': _day,
        'time': _time,
        'name': _name.text.trim(),
        'phone': '+91${_digits(_phone.text)}',
      });
      if (!mounted) return;
      _name.clear();
      _phone.clear();
      setState(() => _confirmedBooking = response);
    } catch (e) {
      if (mounted)
        setState(() {
          _time = '';
          _revision++;
          _error = e.toString();
        });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: Navigator.canPop(context)
            ? AppBar(title: const Text('Patient self-booking'))
            : null,
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: panel(
                  child: Form(
                    key: _form,
                    child: AbsorbPointer(
                      absorbing: _saving,
                      child: Column(
                        spacing: 8,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            spacing: 8,
                            children: [
                              const Icon(
                                Icons.calendar_month_outlined,
                                color: accent,
                              ),
                              Expanded(
                                child: Text(
                                  _clinic.isEmpty
                                      ? 'Clinic appointments'
                                      : _clinic,
                                  style: _heading.copyWith(fontSize: 20),
                                ),
                              ),
                            ],
                          ),
                          _divider,
                          if (_confirmedBooking != null)
                            _confirmed(_confirmedBooking!)
                          else ...[
                            const Text('Book an appointment', style: _heading),
                            dateField(
                              'Appointment date',
                              _day,
                              (v) {
                                if (v != _day)
                                  setState(() {
                                    _day = v;
                                    _time = '';
                                    _error = '';
                                  });
                              },
                              min: today(),
                              max: today(90),
                            ),
                            if (_valid)
                              _Slots(
                                key: ValueKey(_revision),
                                path: '$_path?date=$_day',
                                time: _time,
                                choose: (t) => setState(() => _time = t),
                                clinicName: (name) =>
                                    setState(() => _clinic = name),
                              )
                            else
                              const Text(
                                'Choose a date within the next 90 days.',
                                style: _detail,
                              ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                fieldLabel('Full name'),
                                TextFormField(
                                  controller: _name,
                                  autofillHints: const [AutofillHints.name],
                                  maxLength: 120,
                                  textInputAction: TextInputAction.next,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                    counterText: '',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                  validator: (v) =>
                                      v == null || v.trim().isEmpty
                                      ? 'Enter your full name.'
                                      : null,
                                ),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                fieldLabel('Mobile number'),
                                TextFormField(
                                  controller: _phone,
                                  keyboardType: TextInputType.phone,
                                  autofillHints: const [
                                    AutofillHints.telephoneNumberNational,
                                  ],
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                    TextInputFormatter.withFunction((
                                      old,
                                      next,
                                    ) {
                                      final clean = _digits(next.text);
                                      return clean != next.text
                                          ? TextEditingValue(
                                              text: clean,
                                              selection:
                                                  TextSelection.collapsed(
                                                    offset: clean.length,
                                                  ),
                                            )
                                          : next;
                                    }),
                                  ],
                                  decoration: const InputDecoration(
                                    prefixIcon: Center(
                                      widthFactor: 1,
                                      child: Text('+91'),
                                    ),
                                    hintText: '10-digit number',
                                  ),
                                  validator: (v) =>
                                      RegExp(
                                        r'^[6-9][0-9]{9}$',
                                      ).hasMatch(_digits(v ?? ''))
                                      ? null
                                      : 'Enter a valid 10-digit Indian mobile number.',
                                ),
                              ],
                            ),
                            const Text(
                              'Your name and mobile number will be shared with the clinic to manage your appointment.',
                              style: _detail,
                            ),
                            if (_error.isNotEmpty) errorBox(_error),
                            FilledButton.icon(
                              onPressed:
                                  _time.isEmpty ||
                                      !_valid ||
                                      _name.text.trim().isEmpty ||
                                      _saving
                                  ? null
                                  : _submit,
                              icon: const Icon(
                                Icons.event_available_outlined,
                                size: 18,
                              ),
                              label: Text(
                                _saving ? 'Booking…' : 'Confirm booking',
                              ),
                            ),
                          ],
                        ],
                      ),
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
}

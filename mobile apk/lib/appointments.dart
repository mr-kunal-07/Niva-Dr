import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core.dart';

part 'appointment_widgets.dart';
part 'appointment_booking.dart';
part 'appointment_slots.dart';
part 'appointment_availability.dart';

class AppointmentsScreen extends StatefulWidget {
  const AppointmentsScreen({super.key, required this.query});
  final Map<String, String> query;
  @override
  State<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends State<AppointmentsScreen>
    with WidgetsBindingObserver {
  String _view = 'Day',
      _filter = '',
      _error = '',
      _settingsError = '',
      _changing = '',
      _identityError = '';
  late String _date;
  Json? _settings;
  List<Json>? _items;
  Timer? _refresh;
  int _request = 0, _settingsRequest = 0;
  bool _pending = false;
  bool _opening = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final value = widget.query['date'] ?? '';
    _date = _isDay(value) ? value : today();
    _pending = widget.query.containsKey('appointment');
    _loadSettings();
    _load();
    if (widget.query.containsKey('patient') || widget.query['walkin'] == '1') {
      _pending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openPatient();
      });
    }
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_foreground &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed)
        _load();
    });
  }

  bool get _foreground =>
      mounted &&
      ModalRoute.of(context)?.isCurrent == true &&
      !_opening &&
      _changing.isEmpty;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _foreground) {
      _load();
      _loadSettings();
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final request = ++_settingsRequest;
    try {
      final result = await api.get('appointments/settings') as Json;
      if (!mounted || request != _settingsRequest) return;
      setState(() {
        _settings = result;
        _settingsError = '';
      });
    } catch (e) {
      if (mounted && request == _settingsRequest)
        setState(() => _settingsError = e.toString());
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    final (from, to) = _span(_date, _view);
    try {
      final result = await api.get('appointments?from=$from&to=$to');
      if (!mounted || request != _request) return;
      setState(() {
        _items = rows(result['appointments']);
        _error = '';
      });
      if (_pending) {
        _pending = false;
        final item = _items!
            .where((a) => a['id'] == widget.query['appointment'])
            .firstOrNull;
        if (item == null) {
          toast('Appointment unavailable. Check its new date.');
          return;
        }
        await _book(item: item);
      }
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = e.toString());
    }
  }

  Future<void> _openPatient() async {
    if (_opening) return;
    final patient = widget.query['patient'];
    final walkIn = widget.query['walkin'] == '1';
    if (patient == null) {
      await _book(walkIn: walkIn);
      return;
    }
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(patient)) {
      toast('Patient not found.');
      return;
    }
    setState(() {
      _opening = true;
      _identityError = '';
    });
    try {
      final value = (await api.get('patients/$patient'))['patient'] as Json;
      if (!mounted) return;
      if (value['archived'] == true) {
        toast('Restore the archived patient to book an appointment.');
        return;
      }
      if (ModalRoute.of(context)?.isCurrent == true)
        await _book(person: value, walkIn: walkIn);
    } catch (e) {
      if (mounted) setState(() => _identityError = e.toString());
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _book({Json? item, Json? person, bool walkIn = false}) async {
    if (_changing.isNotEmpty) return;
    final navigate = await _showEditor<String>(
      context,
      _Booking(
        item: item,
        person: person,
        walkIn: walkIn,
        start: _date,
        updated: (next) {
          if (!mounted) return;
          setState(() => _filter = '');
          _choose(next['date'], force: true);
        },
      ),
    );
    if (!mounted) return;
    if (navigate != null) await go(context, navigate);
    if (mounted) await _load();
  }

  Future<void> _options() async {
    final choice = await sheet<String>(
      context,
      'Appointment options',
      Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, 'hours'),
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Availability'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, 'link'),
              icon: const Icon(Icons.link, size: 18),
              label: const Text('Booking link'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'hours') {
      await _availability();
      return;
    }
    final next = await sheet<String>(
      context,
      'Patient self-booking',
      Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (_settings!['enabled'] == true)
              _ShareLink(_settings!['token'])
            else
              const Text(
                'Patients can book available time slots online up to 90 days ahead. Open Availability and enable patient self-booking to create a link.',
              ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, 'hours'),
                  child: const Text('Open availability'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (mounted && next == 'hours') await _availability();
  }

  Future<void> _availability() async {
    if (_settings == null) return;
    final next = await _showEditor<Json>(context, _Availability(_settings!));
    if (!mounted) return;
    if (next != null) {
      _settingsRequest++;
      setState(() {
        _settings = next;
        _settingsError = '';
      });
      toast('Availability saved');
    } else {
      await _loadSettings();
    }
    if (mounted) await _load();
  }

  void _choose(String value, {String? view, bool force = false}) {
    if (!_isDay(value)) return;
    final previous = _span(_date, _view);
    setState(() {
      _view = view ?? _view;
      _date = value;
      if (previous != _span(_date, _view)) {
        _items = null;
        _error = '';
      }
    });
    if (force || _items == null) _load();
  }

  void _step(int delta) {
    _choose(
      _view == 'Month'
          ? _month(_date, delta)
          : _shift(_date, delta * (_view == 'Week' ? 7 : 1)),
    );
  }

  Future<void> _jump() async {
    String value = _date;
    final next = await sheet<String>(
      context,
      'Go to date',
      StatefulBuilder(
        builder: (context, update) => Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            dateField(
              'Calendar date',
              value,
              (v) => update(() => value = v),
              min: '2000-01-01',
              max: '2099-12-31',
            ),
            FilledButton(
              onPressed: _isDay(value)
                  ? () => Navigator.pop(context, value)
                  : null,
              child: const Text('Show day'),
            ),
          ],
        ),
      ),
    );
    if (mounted && next != null) _choose(next, view: 'Day');
  }

  Future<void> _quick(Json item, bool start) async {
    if (_changing.isNotEmpty) return;
    setState(() => _changing = item['id']);
    try {
      if (start) {
        final next = await _startVisit(item);
        if (mounted && ModalRoute.of(context)?.isCurrent == true)
          await go(context, '/patients/${next['patientId']}?visit=1');
      } else {
        await _changeStatus(item, 'checked_in');
        toast('Patient checked in');
      }
    } catch (e) {
      if (mounted) toast(e.toString());
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _changing = '');
      }
    }
  }

  bool _closed(String day) =>
      _settings != null &&
      (_settings!['days'][_weekday(day)]['open'] != true ||
          _settings!['blocked'].contains(day));
  String _hours() {
    if (_closed(_date)) return 'Clinic closed';
    final hours = _settings!['days'][_weekday(_date)];
    final custom = hours['doctorStart'] != null;
    return '${custom ? 'Doctor · ' : ''}${appointmentTime(hours['doctorStart'] ?? hours['start'])} – ${appointmentTime(hours['doctorEnd'] ?? hours['end'])} IST';
  }

  @override
  Widget build(BuildContext context) {
    final all = _items ?? <Json>[];
    final items = all.where((a) => _filter.isEmpty || a['status'] == _filter);
    final daily = items.where((a) => a['date'] == _date);
    final total = all.where((a) => a['date'] == _date);
    final small = MediaQuery.sizeOf(context).width <= 360;
    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_load(), _loadSettings()]);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 22),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Appointments',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                    color: heading,
                    letterSpacing: -.5,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'More appointment options',
                onPressed: _settings == null ? null : _options,
                icon: const Icon(Icons.more_horiz, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            spacing: 8,
            children: [
              Expanded(
                flex: 10,
                child: OutlinedButton.icon(
                  onPressed: _opening ? null : () => _book(walkIn: true),
                  icon: const Icon(Icons.person_add_alt_outlined, size: 17),
                  label: _buttonText('Walk-in'),
                ),
              ),
              Expanded(
                flex: 14,
                child: FilledButton(
                  onPressed: _opening ? null : () => _book(),
                  child: _buttonText('Book appointment'),
                ),
              ),
            ],
          ),
          if (_opening) _waiting,
          if (_identityError.isNotEmpty) _retry(_identityError, _openPatient),
          if (_settingsError.isNotEmpty) _retry(_settingsError, _loadSettings),
          const SizedBox(height: 8),
          GestureDetector(
            onHorizontalDragEnd: (e) {
              final speed = e.primaryVelocity ?? 0;
              if (speed.abs() > 120) _step(speed < 0 ? 1 : -1);
            },
            child: panel(
              padding: EdgeInsets.symmetric(
                horizontal: small ? 8 : 12,
                vertical: 8,
              ),
              child: Column(
                spacing: 8,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(50, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () => _choose(today()),
                        child: const Text(
                          'Today',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Previous ${_view.toLowerCase()}',
                        onPressed: () => _step(-1),
                        icon: const Icon(
                          Icons.chevron_left,
                          color: muted,
                          size: 21,
                        ),
                      ),
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          onPressed: _jump,
                          child: Semantics(
                            label: 'Go to date',
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!small) ...[
                                    const Icon(
                                      Icons.calendar_month_outlined,
                                      size: 17,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    _view == 'Month'
                                        ? _monthLabel(_date)
                                        : date(_date),
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next ${_view.toLowerCase()}',
                        onPressed: () => _step(1),
                        icon: const Icon(
                          Icons.chevron_right,
                          color: muted,
                          size: 21,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    spacing: 5,
                    children: [
                      Expanded(
                        flex: 6,
                        child: Semantics(
                          label: 'Filter appointment status',
                          child: _statusFilter(
                            _filter,
                            (v) => setState(() => _filter = v),
                            all: true,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 5,
                        child: _segments(
                          _views,
                          _view,
                          (v) => _choose(_date, view: v),
                        ),
                      ),
                    ],
                  ),
                  if (_error.isNotEmpty) _retry(_error, _load),
                  if (_items == null && _error.isEmpty) _waiting,
                  if (_items != null) ...[
                    _grid(items),
                    _divider,
                    Row(
                      children: [
                        const Icon(
                          Icons.calendar_month_outlined,
                          size: 18,
                          color: accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${_dayName(_date)}, ${date(_date)} ',
                                  style: _heading,
                                ),
                                TextSpan(
                                  text: '(${daily.length})',
                                  style: _detail,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_settings != null)
                      Row(
                        spacing: 5,
                        children: [
                          const Icon(Icons.schedule, size: 16, color: muted),
                          Expanded(child: Text(_hours(), style: _detail)),
                        ],
                      ),
                    if (total.isNotEmpty)
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 4,
                        children: [
                          for (final status in [
                            'waiting',
                            'in_consultation',
                            'completed',
                          ])
                            Text(
                              '${total.where((a) => a['status'] == status).length} ${statusLabels[status]!.toLowerCase()}',
                              style: _detail.copyWith(
                                fontSize: small ? 11 : 12,
                              ),
                            ),
                        ],
                      ),
                    if (daily.isEmpty)
                      _empty()
                    else
                      for (final item in daily) _entry(item),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(Iterable<Json> items) {
    final day = _view == 'Day';
    final (from, to) = _span(_date, _view);
    final first = day ? _shift(_date, -3) : from;
    final leading = day ? 0 : _day(first).weekday - 1;
    final count = day ? 7 : _day(to).difference(_day(from)).inDays + 1;
    final totals = <String, int>{};
    for (final item in items) {
      final key = item['date'] as String;
      totals[key] = (totals[key] ?? 0) + 1;
    }
    return Column(
      spacing: 3,
      children: [
        if (!day)
          Row(
            children: [
              for (int i = 1; i <= 7; i++)
                Expanded(
                  child: Text(
                    _weekdays[i % 7].substring(0, 3),
                    textAlign: TextAlign.center,
                    style: _detail.copyWith(fontSize: 11),
                  ),
                ),
            ],
          ),
        for (int row = 0; row < leading + count; row += 7)
          Row(
            spacing: 2,
            children: [
              for (int i = row - leading; i < row - leading + 7; i++)
                Expanded(
                  child: (i < 0 || i >= count)
                      ? const SizedBox.shrink()
                      : _cell(
                          _shift(first, i),
                          totals[_shift(first, i)] ?? 0,
                          day,
                        ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _cell(String value, int count, bool day) {
    final selected = value == _date;
    final now = value == today();
    final closed = _closed(value);
    final active = selected && day;
    final color = active
        ? onOrange
        : selected
        ? accent
        : closed && !day
        ? muted
        : ink;
    final enabled = _isDay(value);
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      excludeSemantics: true,
      label:
          '${date(value)}${day ? '' : ', $count appointments'}${closed ? ', closed' : ''}',
      onTap: enabled ? () => _choose(value) : null,
      child: Material(
        color: active
            ? brandOrange
            : selected
            ? accentTint
            : closed && !day
            ? paper
            : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: _radius,
          side: BorderSide(
            color: selected
                ? brandOrange
                : now && !day
                ? line
                : day
                ? Colors.transparent
                : line,
          ),
        ),
        child: InkWell(
          borderRadius: _radius,
          onTap: enabled ? () => _choose(value) : null,
          child: Container(
            constraints: BoxConstraints(minHeight: day ? 52 : 48),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                if (day)
                  Text(
                    _dayName(value).substring(0, 3),
                    style: TextStyle(
                      fontSize: 11,
                      color: active ? onOrange : muted,
                    ),
                  ),
                Container(
                  decoration: BoxDecoration(
                    color: now && !day ? brandOrange : null,
                    borderRadius: _radius,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Text(
                    '${int.parse(value.substring(8))}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: now && !day ? onOrange : color,
                    ),
                  ),
                ),
                if (!day && count > 0)
                  Text(
                    '$count',
                    style: const TextStyle(color: accent, fontSize: 11),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    if (_filter.isNotEmpty)
      return emptyState(
        Icons.calendar_month_outlined,
        'No matching appointments',
        'Try a different status or date.',
        action: OutlinedButton(
          onPressed: () => setState(() => _filter = ''),
          child: const Text('Reset filter'),
        ),
      );
    final closed = _closed(_date);
    return emptyState(
      Icons.calendar_month_outlined,
      'No appointments on this date',
      closed
          ? "Check the doctor's availability or choose a different date."
          : 'Schedule a consultation or register a walk-in.',
      action: OutlinedButton(
        onPressed: closed ? _availability : () => _book(),
        child: Text(closed ? 'View availability' : 'Book a slot'),
      ),
    );
  }

  Widget _entry(Json a) {
    final wait = DateTime.now()
        .difference(DateTime.parse("${a['date']}T${a['time']}:00+05:30"))
        .inMinutes
        .clamp(0, 1440);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _divider,
        InkWell(
          onTap: _changing.isNotEmpty ? null : () => _book(item: a),
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 76,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        appointmentTime(a['time']),
                        style: _strong.copyWith(fontSize: 13),
                      ),
                      Text('${a['duration']} min', style: _detail),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [_person(a), AppointmentBadge(a['status'])],
                  ),
                ),
                const Icon(Icons.chevron_right, color: muted, size: 18),
              ],
            ),
          ),
        ),
        if (_canStart(a))
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              if (a['source'] == 'walk_in' && a['status'] == 'waiting')
                Text('$wait min waiting', style: _detail),
              if (a['status'] == 'scheduled')
                TextButton(
                  onPressed: _changing.isEmpty ? () => _quick(a, false) : null,
                  child: const Text('Check in'),
                ),
              TextButton.icon(
                onPressed: _changing.isEmpty ? () => _quick(a, true) : null,
                icon: const Icon(Icons.medical_services_outlined, size: 16),
                label: Text(_startLabel(a)),
              ),
            ],
          ),
      ],
    );
  }
}

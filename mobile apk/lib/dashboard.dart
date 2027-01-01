import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'appointments.dart';
import 'core.dart';

const _periods = {
  'day': 'Today',
  'yesterday': 'Yesterday',
  'week': '7D',
  'month': '30D',
  'custom': 'Custom',
};
const _link = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w600,
  color: accent,
);
const _small = TextStyle(fontSize: 12, color: muted);
const _label = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink);
const _title = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w600,
  letterSpacing: -.35,
  color: heading,
);
const _divider = Divider(height: 1, color: line);
const _wideDashboard = 720.0;
const _arrow = Icon(Icons.chevron_right, size: 17, color: accent);
final _number = NumberFormat.decimalPattern('en_IN')..maximumFractionDigits = 2;
final _percent = NumberFormat.decimalPattern('en_IN')
  ..maximumFractionDigits = 1;
String _amount(num n) => '₹${_number.format(n)}';
Widget _comparison(num n, num previous) {
  if (n == previous) return const Text('No change', style: _small);
  if (previous == 0) return const Text('New this period', style: _small);
  final percent = _percent.format((n - previous).abs() * 100 / previous);
  return Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '${n > previous ? '↑' : '↓'} $percent%',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: n > previous ? success : accent,
          ),
        ),
        const TextSpan(text: ' vs prior'),
      ],
    ),
    style: _small,
  );
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardState();
}

class _DashboardState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  String _period = 'week', _from = today(-6), _to = today(), _last = today();
  bool? _expanded;
  Timer? _timer;
  int _request = 0, _todayRequest = 0;
  Json? _stats;
  List<Json>? _queue, _reminders;
  String _error = '', _queueError = '', _reminderError = '';
  final _notifications = ValueNotifier<int>(0);
  List<Json> get _due => rows(_stats?['dueToday']);
  int get _count =>
      (_stats?['overdue'] as int? ?? 0) + _due.length + (_queue?.length ?? 0);
  String get _rangeError {
    if (_period != 'custom') return '';
    if (_from.isEmpty || _to.isEmpty)
      return 'Enter both dates in DD/MM/YYYY format.';
    final duration = DateTime.parse(
      '${_to}T00:00:00Z',
    ).difference(DateTime.parse('${_from}T00:00:00Z')).inDays;
    if (duration < 0 || duration >= 366 || _to.compareTo(today()) > 0)
      return 'Choose a valid period of up to 366 days ending today or earlier.';
    return '';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed)
        _refreshVisible();
    });
  }

  void _refreshVisible() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshVisible();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _notifications.dispose();
    super.dispose();
  }

  Future<void> _navigate(String path) async {
    FocusScope.of(context).unfocus();
    await go(context, path);
    if (mounted) await _refresh();
  }

  Future<void> _refresh() async {
    final todayRevision = ++_todayRequest;
    await Future.wait([
      _fetchStats(),
      _fetchToday(todayRevision, true),
      _fetchToday(todayRevision, false),
    ]);
  }

  Future<void> _fetchToday(int revision, bool appointments) async {
    final day = today();
    final path = appointments
        ? 'appointments?from=$day&to=$day'
        : 'reminders?status=scheduled&limit=4';
    List<Json>? items;
    String problem = '';
    try {
      final data = await api.get(path);
      items = appointments
          ? rows(data['appointments'])
                .where(
                  (a) => !const {
                    'completed',
                    'cancelled',
                    'no_show',
                  }.contains(a['status']),
                )
                .toList()
          : rows(data['reminders']);
    } catch (e) {
      problem = e.toString();
    }
    if (!mounted || revision != _todayRequest) return;
    setState(() {
      if (appointments) {
        _queue = items;
        _queueError = problem;
      } else {
        _reminders = items;
        _reminderError = problem;
      }
    });
    _notifications.value++;
  }

  Future<void> _fetchStats() async {
    final id = ++_request;
    if (_rangeError.isNotEmpty) return;
    final last = _period == 'custom'
        ? _to
        : today(_period == 'yesterday' ? -1 : 0);
    final query = _period == 'custom' ? '&from=$_from&to=$_to' : '';
    Json? stats;
    String problem = '';
    try {
      stats = await api.get('dashboard?period=$_period$query') as Json;
    } catch (e) {
      problem = e.toString();
    }
    if (!mounted || id != _request) return;
    setState(() {
      _stats = stats;
      _error = problem;
      _last = last;
    });
    _notifications.value++;
  }

  void _update(String period, {String? from, String? to}) {
    setState(() {
      _period = period;
      _expanded = true;
      _stats = null;
      _error = '';
      if (from != null) _from = from;
      if (to != null) _to = to;
    });
    _fetchStats();
  }

  Future<void> _alerts() async {
    FocusScope.of(context).unfocus();
    final path = await sheet<String>(
      context,
      'Clinic notifications',
      ValueListenableBuilder<int>(
        valueListenable: _notifications,
        builder: (ctx, _, child) {
          Widget row(String label, String target, [String? detail]) => InkWell(
            onTap: () => Navigator.pop(ctx, target),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: line)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label, style: _label),
                        if (detail != null) Text(detail, style: _small),
                      ],
                    ),
                  ),
                  _arrow,
                ],
              ),
            ),
          );
          return Column(
            spacing: 7,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(
                '${_queue?.length ?? '…'} appointments remaining today',
                '/appointments',
              ),
              if (_queueError.isNotEmpty) errorBox(_queueError),
              row(
                '${_stats == null ? '…' : _due.length} follow-ups today · ${_stats?['overdue'] ?? '…'} overdue',
                '/follow-ups',
              ),
              if (_error.isNotEmpty || _rangeError.isNotEmpty)
                errorBox(_error.isEmpty ? _rangeError : _error),
              const SizedBox(height: 2),
              const Text('Next reminders', style: _title),
              if (_reminderError.isNotEmpty)
                errorBox(_reminderError)
              else if (_reminders == null)
                const LinearProgressIndicator()
              else if (_reminders!.isEmpty)
                const Text('No reminders scheduled', style: _small)
              else
                for (final reminder in _reminders!)
                  row(
                    reminder['patientName'],
                    '/patients/${reminder['patientId']}',
                    '${date(reminder['dueAt'], true)} · ${reminder['channel']}',
                  ),
            ],
          );
        },
      ),
    );
    if (mounted && path != null) _navigate(path);
  }

  Future<void> _inspect(String title) async {
    final stats = _stats;
    if (stats == null) return;
    final path = await sheet<String>(
      context,
      title,
      _Details(title, stats, _last),
    );
    if (mounted && path != null) _navigate(path);
  }

  @override
  Widget build(BuildContext context) {
    final hour = istNow().hour;
    final greeting = hour < 12
        ? 'morning'
        : hour < 17
        ? 'afternoon'
        : 'evening';
    final width = MediaQuery.sizeOf(context).width;
    final stats = _stats;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            sliver: SliverToBoxAdapter(
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      'Good $greeting, Doctor',
                      style: _title.copyWith(
                        fontSize: (width * .051).clamp(17, 21).toDouble(),
                        letterSpacing: -.6,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _navigate('/appointments?walkin=1'),
                    icon: const Icon(Icons.person_add_alt_outlined, size: 17),
                    label: const Text('Walk-in', style: _link),
                    style: TextButton.styleFrom(
                      foregroundColor: accent,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                  ),
                ],
              ),
            ),
          ),
          PinnedHeaderSliver(child: _SearchBar(_count, _alerts, _navigate)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                spacing: 8,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _periodSwitch(width),
                  if (_period == 'custom')
                    Row(
                      spacing: 8,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: dateField(
                            'From',
                            _from,
                            (v) => _update('custom', from: v),
                            min: '1900-01-01',
                            max: today(),
                          ),
                        ),
                        Expanded(
                          child: dateField(
                            'To',
                            _to,
                            (v) => _update('custom', to: v),
                            min: _from.isEmpty ? '1900-01-01' : _from,
                            max: today(),
                          ),
                        ),
                      ],
                    ),
                  if (_rangeError.isNotEmpty)
                    errorBox(_rangeError)
                  else if (_error.isNotEmpty) ...[
                    errorBox(_error),
                    OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Try again'),
                    ),
                  ] else if (stats == null)
                    const _Skeleton()
                  else ...[
                    _metrics(stats, width),
                    if (width >= _wideDashboard)
                      Row(
                        spacing: 8,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _queueCard()),
                          Expanded(child: _followUps(stats)),
                        ],
                      )
                    else ...[
                      _queueCard(),
                      _followUps(stats),
                    ],
                    _analytics(stats),
                    _recent(stats),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _periodSwitch(double width) => Container(
    decoration: BoxDecoration(
      border: Border.all(color: line),
      color: Colors.white,
      borderRadius: corners,
    ),
    child: Row(
      children: [
        for (final entry in _periods.entries)
          Expanded(
            flex: switch (entry.key) {
              'yesterday' => 24,
              'custom' => 23,
              'day' => 19,
              _ => 17,
            },
            child: Semantics(
              selected: entry.key == _period,
              button: true,
              onTap: () => _update(entry.key),
              label: switch (entry.key) {
                'week' => '7 days',
                'month' => '30 days',
                'custom' => 'Custom date',
                _ => entry.value,
              },
              excludeSemantics: true,
              child: Material(
                color: entry.key == _period ? brandOrange : Colors.transparent,
                borderRadius: corners,
                child: InkWell(
                  borderRadius: corners,
                  onTap: () => _update(entry.key),
                  child: Container(
                    alignment: Alignment.center,
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        entry.value,
                        style: _link.copyWith(
                          fontSize: (width * .0325).clamp(11, 14).toDouble(),
                          color: entry.key == _period ? onOrange : muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _metrics(Json stats, double width) {
    Widget metric(String title, IconData icon, String field, String? prior) {
      final num value = stats[field];
      final overdue = stats['overdue'] > 0;
      return Expanded(
        child: Semantics(
          button: true,
          label: '$title details',
          child: Material(
            color: Colors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: corners,
              side: BorderSide(color: line),
            ),
            child: InkWell(
              borderRadius: corners,
              onTap: () => _inspect(title),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: width <= 360 ? 8 : 12,
                  vertical: 8,
                ),
                child: Column(
                  spacing: 4,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      spacing: 4,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: _label.copyWith(fontSize: 13, color: muted),
                          ),
                        ),
                        Icon(icon, size: 18, color: accent),
                      ],
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        field == 'paid'
                            ? _amount(value)
                            : _number.format(value),
                        style: _title.copyWith(
                          fontSize: 24,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.65,
                        ),
                      ),
                    ),
                    if (prior != null)
                      _comparison(value, stats[prior])
                    else
                      Text(
                        '${stats['overdue']} overdue today',
                        style: overdue
                            ? _small.copyWith(
                                color: danger,
                                fontWeight: FontWeight.w600,
                              )
                            : _small,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final cards = [
      metric(
        'Patients seen',
        Icons.people_outline,
        'uniquePatients',
        'previousPatients',
      ),
      metric(
        'Visits',
        Icons.medical_services_outlined,
        'visits',
        'previousVisits',
      ),
      metric('Revenue', Icons.currency_rupee, 'paid', 'previousPaid'),
      metric('Follow-ups', Icons.event_available_outlined, 'followUps', null),
    ];
    Widget row(List<Widget> items) => IntrinsicHeight(
      child: Row(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
    );
    if (width >= _wideDashboard) return row(cards);
    return Column(
      spacing: 8,
      children: [row(cards.sublist(0, 2)), row(cards.sublist(2))],
    );
  }

  Widget _heading(String title, String path, {int count = 0, String? suffix}) =>
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          spacing: 4,
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: _title.copyWith(
                      fontSize: MediaQuery.sizeOf(context).width <= 360
                          ? 14
                          : 16,
                    ),
                  ),
                  if (count > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 2,
                        horizontal: 6,
                      ),
                      decoration: const BoxDecoration(
                        color: accentTint,
                        borderRadius: corners,
                      ),
                      child: Text('$count', style: _link),
                    ),
                  if (suffix != null) Text(suffix, style: _small),
                ],
              ),
            ),
            InkWell(
              onTap: () => _navigate(path),
              child: const SizedBox(
                height: 44,
                child: Row(
                  spacing: 3,
                  children: [
                    Text('View all', style: _link),
                    _arrow,
                  ],
                ),
              ),
            ),
          ],
        ),
      );
  Widget _item(Widget child, {VoidCallback? tap}) => InkWell(
    onTap: tap,
    child: Container(
      alignment: Alignment.centerLeft,
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: child,
    ),
  );
  Widget _quiet(IconData icon, String label, String action, String path) =>
      _item(
        Row(
          spacing: 8,
          children: [
            Icon(icon, size: 17, color: accent),
            Expanded(child: Text(label, style: _small.copyWith(fontSize: 13))),
            Expanded(
              child: Text(action, textAlign: TextAlign.end, style: _link),
            ),
          ],
        ),
        tap: () => _navigate(path),
      );
  Widget _queueCard() => panel(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Column(
      children: [
        _heading(
          'Today’s patient queue',
          '/appointments',
          count: _queue?.length ?? 0,
        ),
        if (_queueError.isNotEmpty)
          errorBox(_queueError)
        else if (_queue == null)
          const LinearProgressIndicator()
        else if (_queue!.isEmpty)
          _quiet(
            Icons.event_available_outlined,
            'Queue is clear',
            'Open calendar',
            '/appointments',
          )
        else
          for (final item in _queue!.take(3))
            _item(
              Row(
                spacing: 8,
                children: [
                  Text(
                    appointmentTime(item['time']),
                    style: _small.copyWith(
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Expanded(child: Text(item['name'], style: _label)),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * .37,
                    ),
                    child: AppointmentBadge(item['status']),
                  ),
                ],
              ),
              tap: () => _navigate(
                '/appointments?date=${item['date']}&appointment=${item['id']}',
              ),
            ),
      ],
    ),
  );
  Widget _followUps(Json data) {
    Widget contact(Json p, bool call) {
      final number = p['phone'] as String;
      return IconButton(
        icon: Icon(
          call ? Icons.phone_outlined : Icons.chat_bubble_outline,
          size: 18,
        ),
        tooltip: '${call ? 'Call' : 'WhatsApp'} ${p['name']}',
        style: IconButton.styleFrom(
          foregroundColor: call ? ink : success,
          backgroundColor: call ? paper : successTint,
          shape: const RoundedRectangleBorder(borderRadius: corners),
          minimumSize: const Size(44, 44),
        ),
        onPressed: () => external(
          call
              ? 'tel:$number'
              : 'https://wa.me/${number.replaceAll(RegExp(r'\D'), '')}',
        ),
      );
    }

    return panel(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          _heading('Today’s follow-ups', '/follow-ups', count: _due.length),
          if (_due.isEmpty)
            _quiet(
              Icons.notifications_active_outlined,
              'None due today',
              data['overdue'] > 0 ? '${data['overdue']} overdue' : 'Reminders',
              '/follow-ups',
            )
          else
            for (final p in _due.take(3))
              _item(
                Row(
                  spacing: 4,
                  children: [
                    Expanded(child: _identity(p)),
                    contact(p, true),
                    contact(p, false),
                  ],
                ),
                tap: () => _navigate('/patients/${p['id']}'),
              ),
        ],
      ),
    );
  }

  Widget _recent(Json data) {
    final list = rows(data['recent']);
    return panel(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          _heading(
            'Recent patients',
            '/patients',
            suffix: '· ${data['patients']} active',
          ),
          if (list.isEmpty)
            emptyState(
              Icons.people_outline,
              'Your directory is empty',
              'Register your first patient to begin their visit history.',
              action: OutlinedButton(
                onPressed: () => _navigate('/patients/new'),
                child: const Text('Register patient'),
              ),
            )
          else
            for (final p in list)
              _item(
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    spacing: 4,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Expanded(child: _identity(p)),
                          const Text('View profile', style: _link),
                          _arrow,
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Last visit  ${date(p['lastVisit'])}',
                            style: _small,
                          ),
                          Text('Visits  ${p['visitCount']}', style: _small),
                          Text(p['phone'], style: _small),
                        ],
                      ),
                    ],
                  ),
                ),
                tap: () => _navigate('/patients/${p['id']}'),
              ),
        ],
      ),
    );
  }

  Widget _analytics(Json stats) {
    final points = rows(stats['trend']);
    final hasActivity =
        points.isNotEmpty && (stats['newPatients'] + stats['visits']) > 0;
    final expanded = _expanded ?? hasActivity;
    Widget charts(Widget activity, Widget revenue) =>
        MediaQuery.sizeOf(context).width >= _wideDashboard
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: activity),
              Expanded(child: revenue),
            ],
          )
        : Column(children: [activity, _divider, revenue]);
    return panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Semantics(
                  button: true,
                  expanded: expanded,
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !expanded),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        spacing: 8,
                        children: [
                          const Flexible(
                            child: Text('Analytics', style: _title),
                          ),
                          Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                            size: 20,
                            color: muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (expanded)
                Flexible(
                  child: TextButton(
                    onPressed: () => _inspect('Daily breakdown'),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: Text('Daily breakdown', style: _link)),
                        _arrow,
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (expanded) ...[
            _divider,
            charts(
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  spacing: 8,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Patient activity', style: _title),
                        Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Icon(
                              Icons.square_rounded,
                              size: 10,
                              color: brandOrange,
                            ),
                            Text('Visits', style: _small),
                            Icon(
                              Icons.square_rounded,
                              size: 10,
                              color: _registration,
                            ),
                            Text('New patients', style: _small),
                          ],
                        ),
                      ],
                    ),
                    if (hasActivity)
                      _Plot(
                        points,
                        false,
                        key: ValueKey('activity-$_period-$_last-$_from'),
                      )
                    else
                      emptyState(
                        Icons.medical_services_outlined,
                        'No activity in this period',
                        'Registrations and visits will appear here.',
                        action: OutlinedButton.icon(
                          onPressed: () => _navigate('/patients/new'),
                          icon: const Icon(Icons.add),
                          label: const Text('Add patient'),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  spacing: 8,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Wrap(
                      spacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Revenue', style: _title),
                        Text('Paid amount by visit date', style: _small),
                      ],
                    ),
                    if (points.isNotEmpty && stats['paid'] > 0)
                      _Plot(
                        points,
                        true,
                        key: ValueKey('paid-$_period-$_last-$_from'),
                      )
                    else
                      emptyState(
                        Icons.currency_rupee,
                        'No payments recorded',
                        'Enter the amount paid when saving a visit.',
                        action: TextButton(
                          onPressed: () => _navigate('/patients'),
                          child: const Text('Find a patient'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Widget _identity(Json person) => Row(
  spacing: 8,
  children: [
    avatar(person, size: 34),
    Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(person['name'], style: _label),
          Text(patientID(person['number']), style: _small),
        ],
      ),
    ),
  ],
);

class _SearchBar extends StatefulWidget {
  const _SearchBar(this.count, this.alerts, this.open);
  final int count;
  final VoidCallback alerts;
  final ValueChanged<String> open;
  @override
  State<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends State<_SearchBar> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  Timer? _wait;
  int _id = 0;
  List<Json>? _matches;
  String _error = '';
  @override
  void initState() {
    super.initState();
    _focus.addListener(_change);
    _search.addListener(_change);
  }

  void _change() {
    _wait?.cancel();
    final term = _search.text.trim();
    final id = ++_id;
    setState(() {
      _matches = null;
      _error = '';
    });
    if (!_focus.hasFocus || term.isEmpty) return;
    _wait = Timer(const Duration(milliseconds: 220), () async {
      try {
        final data = await api.get(
          'patients?limit=5&q=${Uri.encodeQueryComponent(term)}',
        );
        if (mounted && id == _id)
          setState(() => _matches = rows(data['patients']));
      } catch (e) {
        if (mounted && id == _id) setState(() => _error = e.toString());
      }
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    color: paper,
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    child: TextFieldTapRegion(
      child: Column(
        spacing: 4,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  focusNode: _focus,
                  maxLength: 120,
                  textInputAction: TextInputAction.search,
                  onEditingComplete: () {},
                  onTapOutside: (_) => _focus.unfocus(),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: MediaQuery.sizeOf(context).width < 360
                        ? 'Name, mobile or ID'
                        : 'Search name, mobile or ID',
                    isDense: true,
                    prefixIcon: const Icon(
                      Icons.search,
                      size: 20,
                      color: muted,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 42,
                      minHeight: 44,
                    ),
                    suffixIcon: _search.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear search',
                            onPressed: _search.clear,
                            icon: const Icon(Icons.close, size: 18),
                          )
                        : null,
                  ),
                ),
              ),
              Badge.count(
                count: widget.count,
                backgroundColor: brandOrange,
                textColor: onOrange,
                isLabelVisible: widget.count > 0,
                offset: const Offset(-2, 1),
                child: IconButton.outlined(
                  tooltip: 'Notifications, ${widget.count} active items',
                  icon: const Icon(
                    Icons.notifications_active_outlined,
                    size: 19,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    foregroundColor: ink,
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: stroke),
                    shape: const RoundedRectangleBorder(borderRadius: corners),
                  ),
                  onPressed: widget.alerts,
                ),
              ),
            ],
          ),
          if (_focus.hasFocus && _search.text.trim().isNotEmpty)
            panel(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.min(
                    260,
                    math.max(
                      80,
                      (MediaQuery.sizeOf(context).height -
                          MediaQuery.viewInsetsOf(context).bottom -
                          185),
                    ),
                  ),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error.isNotEmpty)
                        errorBox(_error)
                      else if (_matches == null)
                        const LinearProgressIndicator()
                      else if (_matches!.isEmpty)
                        TextButton(
                          onPressed: () => widget.open('/patients/new'),
                          child: const Text('No matches · Add patient'),
                        )
                      else
                        for (final p in _matches!)
                          InkWell(
                            onTap: () => widget.open('/patients/${p['id']}'),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: _identity(p),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Details extends StatelessWidget {
  const _Details(this.title, this.stats, this.last);
  final String title, last;
  final Json stats;
  @override
  Widget build(BuildContext context) {
    final points = rows(stats['trend']).reversed.toList();
    final end = DateTime.parse('${last}T00:00:00Z');
    String day(int offset) => date(
      end.subtract(Duration(days: offset)).toIso8601String().substring(0, 10),
    );
    final (key, previous, description) = switch (title) {
      'Patients seen' => (
        'uniquePatients',
        'previousPatients',
        'Each patient is counted once, even with multiple visits.',
      ),
      'Visits' => (
        'visits',
        'previousVisits',
        'All recorded visits, including repeat visits.',
      ),
      'Revenue' => (
        'paid',
        'previousPaid',
        'Payments are grouped by visit date. Unpaid balances and unrecorded payments are excluded.',
      ),
      _ => ('', '', ''),
    };
    Widget number(String label, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: _small),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              title == 'Revenue'
                  ? _amount(stats[value])
                  : _number.format(stats[value]),
              style: _title.copyWith(fontSize: 22),
            ),
          ),
        ],
      ),
    );
    Widget pair(String label, int n) => Row(
      children: [
        Expanded(child: Text(label)),
        Text(_number.format(n), style: _label),
      ],
    );
    Widget row(
      String date,
      String registrations,
      String visits,
      String paid, {
      bool heading = false,
    }) {
      final items = [date, registrations, visits, paid];
      return Container(
        constraints: const BoxConstraints(minHeight: 40),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: line)),
        ),
        child: Row(
          spacing: 4,
          children: [
            for (int i = 0; i < items.length; i++)
              Expanded(
                flex: const [31, 14, 16, 39][i],
                child: Align(
                  alignment: i == 0
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      items[i],
                      style: _small.copyWith(
                        color: ink,
                        fontWeight: heading || i == 3
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${points.length > 1 ? '${day(points.length - 1)} – ' : ''}${date(last)} · IST',
          style: _small,
        ),
        if (key.isNotEmpty) ...[
          Row(
            spacing: 12,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              number('Selected period', key),
              number(
                points.length == 1
                    ? 'Previous day'
                    : 'Previous ${points.length} days',
                previous,
              ),
            ],
          ),
          Text(description),
        ],
        if (title == 'Patients seen') ...[
          pair('New registrations', stats['newPatients']),
          pair('Total active profiles', stats['patients']),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, '/patients'),
            child: const Text('Open directory'),
          ),
        ] else if (title == 'Follow-ups') ...[
          pair('Due in selected period', stats['followUps']),
          pair('Due today', rows(stats['dueToday']).length),
          pair('Overdue', stats['overdue']),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, '/follow-ups'),
            child: const Text('Review follow-ups'),
          ),
        ] else
          Column(
            children: [
              row('Date', 'New', 'Visits', 'Paid', heading: true),
              for (final (i, d) in points.indexed)
                row(
                  day(i),
                  '${d['patients']}',
                  '${d['visits']}',
                  _amount(d['paid']),
                ),
            ],
          ),
      ],
    );
  }
}

// Aggregate longer periods in the same groups of days as the web dashboard.
class _Bin {
  const _Bin(this.label, this.visits, this.registrations, this.paid);
  final String label;
  final num visits, registrations, paid;
  static List<_Bin> group(List<Json> points) {
    final bins = <_Bin>[];
    final step = (points.length / 31).ceil();
    for (int i = 0; i < points.length; i += step) {
      final range = points.sublist(i, math.min(points.length, i + step));
      num sum(String key) => range.fold<num>(0, (a, b) => a + (b[key] as num));
      final label = range.length == 1
          ? range.first['label']
          : '${range.first['label']} – ${range.last['label']}';
      bins.add(_Bin(label, sum('visits'), sum('patients'), sum('paid')));
    }
    return bins;
  }
}

const _registration = Color(0xff94a3b8);

class _Plot extends StatefulWidget {
  const _Plot(this.points, this.revenue, {super.key});
  final List<Json> points;
  final bool revenue;
  @override
  State<_Plot> createState() => _PlotState();
}

class _PlotState extends State<_Plot> {
  int? index;
  @override
  Widget build(BuildContext context) {
    final bins = _Bin.group(widget.points);
    final last = bins.length - 1;
    final selected = (index ?? last).clamp(0, last);
    final point = bins[selected];
    final revenue = widget.revenue;
    String valueFor(_Bin p) => revenue
        ? _amount(p.paid)
        : '${p.visits} visits · ${p.registrations} new';
    String describe(int i) => '${bins[i].label}, ${valueFor(bins[i])}';
    final step =
        (bins.fold<num>(
                  4,
                  (max, b) =>
                      math.max(max, math.max(b.visits, b.registrations)),
                ) /
                4)
            .ceil();
    final margin = revenue ? 0.0 : 32.0;
    final labels = widget.points;
    final byWeekday =
        labels.length <= 7 && !labels.first['label'].contains('/');
    Alignment tickAlignment(int i) {
      if (byWeekday || labels.length == 1) return Alignment.center;
      if (i == 0) return Alignment.centerLeft;
      if (i == labels.length - 1) return Alignment.centerRight;
      return Alignment.center;
    }

    return Column(
      spacing: 4,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(point.label, style: _small),
            Text(valueFor(point), style: _label.copyWith(fontSize: 13)),
          ],
        ),
        Semantics(
          label: revenue
              ? 'Payments by visit date'
              : 'Visits and new registrations by date',
          value: describe(selected),
          increasedValue: selected < last ? describe(selected + 1) : null,
          decreasedValue: selected > 0 ? describe(selected - 1) : null,
          onIncrease: selected < last
              ? () => setState(() => index = selected + 1)
              : null,
          onDecrease: selected > 0
              ? () => setState(() => index = selected - 1)
              : null,
          child: SizedBox(
            height: 136,
            child: LayoutBuilder(
              builder: (context, box) {
                void choose(Offset offset) {
                  final i =
                      (((offset.dx - margin) / (box.maxWidth - margin)) *
                              bins.length)
                          .floor()
                          .clamp(0, last);
                  if (i != index) setState(() => index = i);
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (e) => choose(e.localPosition),
                  onHorizontalDragUpdate: (e) => choose(e.localPosition),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        left: margin,
                        top: 8,
                        bottom: 8,
                        child: CustomPaint(
                          painter: _Chart(bins, revenue, selected, step),
                        ),
                      ),
                      if (!revenue)
                        for (int i = 0; i <= 4; i++)
                          Positioned(
                            top: (box.maxHeight - 16) * i / 4,
                            left: 0,
                            width: margin - 5,
                            height: 16,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${(4 - i) * step}',
                                  style: _small.copyWith(fontSize: 10),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(left: margin),
          child: Row(
            children: [
              for (final entry in labels.indexed)
                if (entry.$1 == 0 ||
                    entry.$1 == labels.length - 1 ||
                    byWeekday ||
                    (labels.length > 5 && entry.$1 == labels.length ~/ 2))
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: tickAlignment(entry.$1),
                      child: Text(
                        entry.$2['label'],
                        style: _small.copyWith(fontSize: 11),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Chart extends CustomPainter {
  const _Chart(this.bins, this.revenue, this.selected, this.step);
  final List<_Bin> bins;
  final bool revenue;
  final int selected, step;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = line
      ..strokeWidth = 1;
    final rows = revenue ? 3 : 4;
    for (int i = 0; i <= rows; i++) {
      final y = size.height * i / rows;
      for (double x = 0; x < size.width; x += 6) {
        canvas.drawLine(Offset(x, y), Offset(x + 3, y), grid);
      }
    }
    final width = size.width / bins.length;
    if (revenue) {
      final peak = bins.fold<num>(1, (v, d) => math.max(v, d.paid));
      final points = [
        for (final (i, p) in bins.indexed)
          Offset(width * (i + .5), size.height * (1 - p.paid / peak)),
      ];
      final area = Path()..moveTo(points.first.dx, size.height);
      for (final p in points) {
        area.lineTo(p.dx, p.dy);
      }
      area.lineTo(points.last.dx, size.height);
      area.close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x40f97316), Color(0x07f97316)],
          ).createShader(Offset.zero & size),
      );
      final linePaint = Paint()
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = brandOrange;
      for (int i = 1; i < points.length; i++) {
        canvas.drawLine(points[i - 1], points[i], linePaint);
      }
      canvas.drawCircle(points[selected], 6, Paint()..color = Colors.white);
      canvas.drawCircle(points[selected], 4, linePaint);
    } else {
      final w = math.min(17.0, width * .37);
      for (final (i, p) in bins.indexed) {
        final cx = width * (i + .5);
        if (i == selected)
          canvas.drawRect(
            Rect.fromLTWH(i * width, 0, width, size.height),
            Paint()..color = accentTint,
          );
        void bar(num value, double x, Color color) {
          final h = value * size.height / (step * 4);
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              Rect.fromLTWH(x, size.height - h, w, h),
              topLeft: const Radius.circular(3),
              topRight: const Radius.circular(3),
            ),
            Paint()..color = color,
          );
        }

        bar(p.visits, cx - w * 1.1, brandOrange);
        bar(p.registrations, cx + w * .1, _registration);
      }
    }
  }

  @override
  bool shouldRepaint(_Chart old) =>
      old.bins != bins || old.selected != selected || old.revenue != revenue;
}

class _Skeleton extends StatefulWidget {
  const _Skeleton();
  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _opacity = AnimationController(
    vsync: this,
    lowerBound: .4,
    upperBound: 1,
    duration: const Duration(milliseconds: 850),
  )..repeat(reverse: true);
  @override
  void dispose() {
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget block(double width) => FractionallySizedBox(
      widthFactor: width,
      child: Container(
        height: 14,
        decoration: const BoxDecoration(color: line, borderRadius: corners),
      ),
    );
    Widget card() => panel(
      child: Column(
        spacing: 14,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [block(.7), block(.4), block(.55)],
      ),
    );
    return Semantics(
      label: 'Loading dashboard',
      child: FadeTransition(
        opacity: _opacity,
        child: Column(
          spacing: 9,
          children: [
            for (int i = 0; i < 2; i++)
              Row(
                spacing: 8,
                children: [
                  Expanded(child: card()),
                  Expanded(child: card()),
                ],
              ),
            card(),
            card(),
          ],
        ),
      ),
    );
  }
}

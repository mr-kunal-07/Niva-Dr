part of 'appointments.dart';

const statusLabels = {
  'scheduled': 'Scheduled',
  'checked_in': 'Checked in',
  'waiting': 'Waiting',
  'in_consultation': 'In consultation',
  'completed': 'Completed',
  'cancelled': 'Cancelled',
  'no_show': 'No-show',
};
const _terminal = {'completed', 'cancelled', 'no_show'};
const _weekdays = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const _views = ['Day', 'Week', 'Month'];
DateTime _day(String date) => DateTime.parse('${date}T00:00:00Z');
String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);
String _shift(String d, int offset) =>
    _ymd(_day(d).add(Duration(days: offset)));
String _month(String date, int offset) {
  final d = _day(date);
  return _ymd(DateTime.utc(d.year, d.month + offset, 1));
}

int _weekday(String d) => _day(d).weekday % 7;
String _dayName(String day) => _weekdays[_weekday(day)];
String _monthLabel(String day) {
  final d = _day(day);
  return '${_months[d.month - 1]} ${d.year}';
}

bool _isDay(String v) {
  if (!RegExp(r'^20\d\d-\d\d-\d\d$').hasMatch(v)) return false;
  final d = DateTime.tryParse('${v}T00:00:00Z');
  return d != null && _ymd(d) == v;
}

(String, String) _span(String day, String view) {
  if (view == 'Month') return (_month(day, 0), _shift(_month(day, 1), -1));
  if (view == 'Week') {
    final mon = _shift(day, 1 - _day(day).weekday);
    return (mon, _shift(mon, 6));
  }
  return (day, day);
}

String appointmentTime(String value) {
  final parts = value.split(':');
  if (parts.length < 2) return value;
  final hr = int.tryParse(parts.first);
  if (hr == null) return value;
  return '${hr % 12 == 0 ? 12 : hr % 12}:${parts[1]} ${hr < 12 ? 'am' : 'pm'}';
}

class AppointmentBadge extends StatelessWidget {
  final String status;
  const AppointmentBadge(this.status, {super.key});
  @override
  Widget build(BuildContext context) {
    final (tone, tint) = switch (status) {
      'scheduled' => (0xff835d0a, 0xfffff5d7),
      'checked_in' => (0xff1750a0, 0xffe7f2ff),
      'waiting' => (0xffa24b0c, 0xffffecdc),
      'in_consultation' => (0xff7646a8, 0xfff3eaff),
      'completed' => (0xff156646, 0xffe2f8eb),
      'cancelled' => (0xffa23731, 0xffffebea),
      _ => (0xff56625f, 0xffeef1f1),
    };
    return Container(
      decoration: BoxDecoration(
        color: Color(tint),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: Color(tone)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              statusLabels[status] ?? status,
              style: TextStyle(
                color: Color(tone),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _strong = TextStyle(
  fontWeight: FontWeight.w600,
  color: ink,
  fontSize: 14,
);
const _heading = TextStyle(
  fontWeight: FontWeight.w700,
  color: ink,
  fontSize: 16,
);
const _detail = TextStyle(fontSize: 12, color: muted, height: 1.4);
const _divider = Divider(color: line, height: 1);
const _radius = BorderRadius.all(Radius.circular(8));
Widget _buttonText(String label) =>
    FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1));

Widget _segments(
  List<String> labels,
  String current,
  ValueChanged<String> select,
) {
  return Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      borderRadius: _radius,
      color: const Color(0xffeaf1ee),
      border: Border.all(color: line),
    ),
    child: Row(
      children: [
        for (final label in labels)
          Expanded(
            flex: label.length > 4 ? 5 : 4,
            child: Semantics(
              selected: current == label,
              button: true,
              child: Material(
                color: current == label ? Colors.white : Colors.transparent,
                shadowColor: Colors.black12,
                elevation: current == label ? 2 : 0,
                borderRadius: _radius,
                child: InkWell(
                  borderRadius: _radius,
                  onTap: () => select(label),
                  child: Container(
                    alignment: Alignment.center,
                    constraints: const BoxConstraints(minHeight: 38),
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: current == label ? green : muted,
                          fontSize: 12,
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
}

Widget _statusFilter(
  String status,
  ValueChanged<String> changed, {
  bool all = false,
}) {
  return DropdownButtonFormField<String>(
    key: ValueKey(status),
    initialValue: status,
    isExpanded: true,
    style: const TextStyle(fontSize: 14, color: ink),
    decoration: const InputDecoration(
      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      isDense: true,
    ),
    items: [
      if (all)
        const DropdownMenuItem(
          value: '',
          child: Text('All statuses', overflow: TextOverflow.ellipsis),
        ),
      for (final option in statusLabels.entries)
        if (all || option.key != 'cancelled')
          DropdownMenuItem(
            value: option.key,
            child: Text(option.value, overflow: TextOverflow.ellipsis),
          ),
    ],
    onChanged: (newValue) {
      if (newValue != null) changed(newValue);
    },
  );
}

Widget _notice(String message) => Container(
  padding: const EdgeInsets.all(12),
  decoration: const BoxDecoration(
    color: Color(0xfffff8e8),
    borderRadius: _radius,
  ),
  child: Text(
    message,
    style: const TextStyle(color: Color(0xff855520), fontSize: 13),
  ),
);
Widget _retry(String message, VoidCallback retry) => Column(
  children: [
    errorBox(message),
    TextButton.icon(
      onPressed: retry,
      icon: const Icon(Icons.refresh, size: 18),
      label: const Text('Try again'),
    ),
  ],
);
const _waiting = Padding(
  padding: EdgeInsets.all(16),
  child: Center(
    child: SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  ),
);

// Appointment editors keep the primary action reachable while the keyboard is shown.
Future<T?> _showEditor<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(top: false, child: child),
      ),
    );

class _Editor extends StatelessWidget {
  const _Editor({
    required this.title,
    required this.close,
    required this.children,
    required this.busy,
    this.footer,
    this.formKey,
    this.error = '',
    this.scroll,
  });
  final String title, error;
  final Widget? footer;
  final List<Widget> children;
  final VoidCallback close;
  final bool busy;
  final GlobalKey<FormState>? formKey;
  final ScrollController? scroll;
  @override
  Widget build(BuildContext context) {
    final errorBoxWidget = errorBox(error);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) close();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 6, 2),
            child: Row(
              children: [
                Expanded(child: Text(title, style: _heading)),
                IconButton(
                  icon: const Icon(Icons.close, size: 20, color: muted),
                  tooltip: 'Close',
                  onPressed: busy ? null : close,
                ),
              ],
            ),
          ),
          _divider,
          Flexible(
            child: SingleChildScrollView(
              controller: scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: AbsorbPointer(
                absorbing: busy,
                child: Form(
                  key: formKey,
                  child: Column(
                    spacing: 10,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
          if (error.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    (MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom) *
                    .2,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: errorBoxWidget,
              ),
            ),
          if (footer != null) ...[
            _divider,
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: footer!,
            ),
          ],
        ],
      ),
    );
  }
}

bool _canStart(Json item) =>
    item['date'] == today() &&
    (item['patientId'] ?? '').isNotEmpty &&
    !_terminal.contains(item['status']);
String _startLabel(Json item) => item['status'] == 'in_consultation'
    ? 'Open consultation'
    : 'Start consultation';
Future<Json> _changeStatus(Json item, String status) async =>
    await api.patch('appointments/${item['id']}', {
          'version': item['version'],
          'status': status,
        })
        as Json;
Future<Json> _startVisit(Json item) async {
  if (!_canStart(item))
    throw StateError('Select a linked appointment for today.');
  return item['status'] == 'in_consultation'
      ? item
      : await _changeStatus(item, 'in_consultation');
}

String _personInfo(Json person) =>
    '${(person['number'] ?? 0) > 0 ? '${patientID(person['number'])} · ' : ''}${person['phone']}';
Widget _person(Json person, {String prefix = ''}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text('$prefix${person['name']}', style: _strong),
    const SizedBox(height: 3),
    Text(_personInfo(person), style: _detail),
  ],
);

Widget _confirmed(Json item) {
  final walkIn = item['source'] == 'walk_in';
  return Container(
    padding: const EdgeInsets.all(12),
    decoration: const BoxDecoration(color: mint, borderRadius: _radius),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.check_circle_outline, color: green),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            spacing: 4,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                walkIn ? 'Walk-in registered' : 'Appointment confirmed',
                style: _heading,
              ),
              Text(
                '${_dayName(item['date'])}, ${date(item['date'])} · ${appointmentTime(item['time'])} IST',
              ),
              Text(
                walkIn
                    ? 'Added to the waiting queue'
                    : '${item['duration']} minute consultation',
                style: _detail,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

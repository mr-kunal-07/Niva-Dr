import 'dart:async';
import 'package:flutter/material.dart';
import 'core.dart';
import 'patient_widgets.dart';
import 'patients.dart' show manageConsent;

part 'patient_reminder_editor.dart';

const _channels = {'whatsapp': 'WhatsApp', 'sms': 'SMS'};
const _statuses = {
  '': 'All statuses',
  'scheduled': 'Scheduled',
  'accepted': 'Accepted',
  'delivered': 'Delivered',
  'failed': 'Failed',
  'cancelled': 'Cancelled',
  'unknown': 'Unknown',
  'sending': 'Sending',
};

class FollowUpsScreen extends StatelessWidget {
  const FollowUpsScreen({super.key});
  @override
  Widget build(BuildContext context) => const _Reminders();
}

class PatientReminders extends StatelessWidget {
  const PatientReminders({
    super.key,
    required this.patient,
    this.onConsentChanged,
  });
  final Json patient;
  final VoidCallback? onConsentChanged;
  @override
  Widget build(BuildContext context) =>
      _Reminders(patient: patient, onConsentChanged: onConsentChanged);
}

class _Reminders extends StatefulWidget {
  const _Reminders({this.patient, this.onConsentChanged});
  final Json? patient;
  final VoidCallback? onConsentChanged;
  @override
  State<_Reminders> createState() => _RemindersState();
}

class _RemindersState extends State<_Reminders> with WidgetsBindingObserver {
  final search = TextEditingController();
  final scroll = ScrollController();
  int page = 1, total = 0, request = 0, followRequest = 0, visible = 10;
  int? filter;
  String status = '', error = '', followError = '';
  List<Json>? reminders, returns;
  Json? channels;
  bool expanded = false, warningOpen = false;
  bool get single => widget.patient != null;
  int get limit => single ? 5 : 12;
  late final Timer refresh;
  late final Timer? followRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
    refresh = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_current) _history();
    });
    followRefresh = single
        ? null
        : Timer.periodic(const Duration(minutes: 1), (_) {
            if (_current) _followUps();
          });
  }

  bool get _current =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      ModalRoute.isCurrentOf(context) == true;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _current) _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    followRefresh?.cancel();
    refresh.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    await Future.wait([_history(), if (!single) _followUps()]);
  }

  Future<void> _history() async {
    final ticket = ++request;
    final id = widget.patient?['id'] ?? '';
    try {
      final result = await api.get(
        'reminders?patientId=$id&status=$status&page=$page&limit=$limit',
      );
      if (!mounted || ticket != request) return;
      final int count = result['total'];
      if (page > 1 && (page - 1) * limit >= count) {
        page = count == 0 ? 1 : (count / limit).ceil();
        await _history();
        return;
      }
      setState(() {
        error = '';
        total = count;
        channels = result['channels'];
        reminders = rows(result['reminders']);
      });
    } catch (e) {
      if (mounted && ticket == request) setState(() => error = e.toString());
    }
  }

  // The API pages each group together. A single page cannot determine the
  // tab counts, the matching rows, or whether a later tab is empty.
  Future<void> _followUps() async {
    final ticket = ++followRequest;
    const changed =
        'Follow-ups changed while loading. Refresh to see the latest list.';
    try {
      final first = await api.get('follow-ups?page=1');
      final int count = first['total'];
      final result = [...rows(first['items'])];
      final pages = (count / 10).ceil();
      for (var i = 2; i <= pages; i += 3) {
        if (!mounted || ticket != followRequest) return;
        final batch = await Future.wait([
          for (var j = i; j < i + 3 && j <= pages; j++)
            api.get('follow-ups?page=$j'),
        ]);
        for (final next in batch) {
          if (next['total'] != count) throw changed;
          result.addAll(rows(next['items']));
        }
      }
      if (result.length != count ||
          result.map((p) => (p['id'], p['followUp'])).toSet().length != count)
        throw changed;
      if (mounted && ticket == followRequest)
        setState(() {
          returns = result;
          followError = '';
        });
    } catch (e) {
      if (mounted && ticket == followRequest)
        setState(() => followError = e.toString());
    }
  }

  void _historyPage(int to, {String? selection}) {
    setState(() {
      page = to;
      status = selection ?? status;
      reminders = null;
      error = '';
    });
    _history();
  }

  Future<void> _open(String path) async {
    FocusScope.of(context).unfocus();
    await go(context, path);
    if (mounted) await _reload();
  }

  Future<void> _edit([String kind = 'new', Json? item]) async {
    bool changed = false;
    final saved = await _showEditor(
      context,
      channels!,
      patient: widget.patient,
      kind: kind,
      item: item,
      onConsent: () => changed = true,
    );
    if (!mounted) return;
    if (saved) {
      setState(() {
        expanded = true;
        if (kind == 'new') {
          status = '';
          page = 1;
          reminders = null;
        }
      });
    }
    if (changed && widget.onConsentChanged != null) {
      widget.onConsentChanged!();
      return;
    }
    if (saved || changed) await _reload();
  }

  void _search(String value) => setState(() {
    filter = null;
    visible = 10;
  });
  void _switch(int index) {
    if (index < 0 || index > 2) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      filter = index;
      visible = 10;
    });
  }

  Widget _scheduleButton() => patientButton(
    'Schedule reminder',
    channels == null ? null : () => _edit(),
    icon: Icons.add,
    primary: !single,
    plain: single,
    compact: single,
  );
  Widget _returnCard(Json p, int tab, String day) {
    final contact = api.profile['whatsappNumber'] ?? '';
    final name = api.profile['clinicName'] ?? '';
    final String when = p['followUp'];
    final lateDays = DateTime.parse(
      '${day}T00:00Z',
    ).difference(DateTime.parse('${when}T00:00Z')).inDays;
    final consent = p['whatsappConsent'] == true;
    final message = consent
        ? [
            "Hello, this is ${name == '' ? 'your clinic' : name}.",
            tab == 0
                ? 'Your follow-up was due on ${date(when)}. Please contact us to reschedule.'
                : 'This is a reminder for your follow-up on ${date(when)}. Please confirm your availability.',
            if (contact != '') 'Clinic WhatsApp: $contact',
          ].join(' ')
        : null;
    final path = '/patients/${p['id']}';
    return panel(
      child: patientColumn([
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Expanded(child: patientIdentity(p, onTap: () => _open(path))),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(date(when), style: patientLabel.copyWith(fontSize: 13)),
                Text(
                  switch (tab) {
                    0 => '${lateDays}d overdue',
                    1 => 'Today',
                    _ => 'Upcoming',
                  },
                  style: patientSmall.copyWith(
                    color: tab == 0 ? dangerInk : muted,
                  ),
                ),
              ],
            ),
          ],
        ),
        Row(
          children: [
            Expanded(child: Text(p['phone'], style: patientSubtle)),
            if (!consent)
              Flexible(
                child: patientButton(
                  'Manage consent',
                  () => _open('$path?consent=1'),
                  plain: true,
                  compact: true,
                ),
              ),
          ],
        ),
        patientContactActions(p, whatsappText: message),
      ], gap: consent ? 10 : 2),
    );
  }

  Widget _footer() {
    final contact = api.profile['whatsappNumber'] ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
      child: patientColumn([
        Align(
          alignment: Alignment.centerLeft,
          child: patientButton(
            contact == '' ? 'Set clinic WhatsApp number' : contact,
            () => _open('/profile'),
            plain: true,
            compact: true,
            icon: Icons.chat_bubble_outline,
          ),
        ),
        const Text(
          'Chats open in your signed-in WhatsApp account. Review drafts before sending.',
          style: patientSmall,
        ),
      ], gap: 0),
    );
  }

  Widget _row(Json r) {
    final String state = r['status'];
    final failed = state == 'failed';
    final (tone, tint) = switch (state) {
      'failed' => (dangerInk, dangerTint),
      'delivered' || 'accepted' => (success, successTint),
      'cancelled' || 'unknown' => (muted, layer),
      _ => (accent, accentTint),
    };
    final label = failed ? 'Retry' : 'Reschedule';
    final action = failed ? 'retry' : 'reschedule';
    final editable =
        (failed || state == 'scheduled') && widget.patient?['archived'] != true;
    final identity = {
      'name': r['patientName'],
      'id': r['patientId'],
      'number': r['number'],
    };
    return patientColumn([
      patientLine,
      if (!single)
        patientIdentity(
          identity,
          onTap: () => _open('/patients/${r['patientId']}'),
        ),
      patientColumn([
        Text(
          '${_channels[r['channel']]} · ${date(r['dueAt'], true)} IST',
          style: patientLabel,
        ),
        Text('Follow-up on ${date(r['followUp'])}', style: patientSmall),
      ], gap: 2),
      Row(
        spacing: 5,
        children: [
          Flexible(
            flex: 2,
            fit: FlexFit.tight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: tint,
                ),
                child: Text(
                  _statuses[state] ?? state,
                  style: patientSmall.copyWith(
                    color: tone,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          if (editable) ...[
            Flexible(
              child: patientButton(
                label,
                () => _edit(action, r),
                plain: true,
                compact: true,
              ),
            ),
            Flexible(
              child: patientButton(
                'Cancel',
                () => _edit('cancel', r),
                plain: true,
                danger: true,
                compact: true,
              ),
            ),
          ],
        ],
      ),
      if ((r['lastError'] ?? '') != '')
        Text(r['lastError'], style: patientSmall.copyWith(color: dangerInk)),
    ], gap: 7);
  }

  Widget _historyPanel() {
    final show = single || expanded;
    final warning = channels == null
        ? ''
        : _channels.entries
              .where((e) => channels![e.key] != true)
              .map((e) => e.value)
              .join(' and ');
    return panel(
      child: patientColumn([
        if (!single && warning != '')
          InkWell(
            onTap: () => setState(() => warningOpen = !warningOpen),
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xfffff7e7),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$warning delivery is off',
                          style: patientSubtle.copyWith(color: warningInk),
                        ),
                      ),
                      Icon(
                        warningOpen ? Icons.expand_less : Icons.expand_more,
                        color: warningInk,
                        size: 18,
                      ),
                    ],
                  ),
                  if (warningOpen)
                    const Text(
                      'Reminders for disabled channels stay queued until delivery is enabled. Past follow-up dates will be skipped.',
                      style: patientSmall,
                    ),
                ],
              ),
            ),
          ),
        InkWell(
          onTap: single ? null : () => setState(() => expanded = !expanded),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              spacing: 6,
              children: [
                const Icon(Icons.more_time_outlined, size: 20, color: accent),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      single ? 'Reminders' : 'Reminder history',
                      style: patientHeading,
                    ),
                  ),
                ),
                if (!single)
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                  )
                else if (widget.patient!['archived'] != true)
                  Flexible(flex: 2, child: _scheduleButton()),
              ],
            ),
          ),
        ),
        if (!single && expanded)
          patientChoice(
            status,
            _statuses,
            (value) => _historyPage(1, selection: value),
          ),
        if (error.isNotEmpty)
          patientRetry(error, _history)
        else if (show) ...[
          if (reminders == null)
            patientLoading()
          else if (reminders!.isEmpty)
            emptyState(
              Icons.notifications_none,
              'No reminders here',
              status != ''
                  ? 'Try a different status.'
                  : widget.patient?['archived'] == true
                  ? 'Restore this profile to schedule reminders.'
                  : 'Schedule a reminder for the next follow-up date.',
              action: status != ''
                  ? patientButton(
                      'Clear filter',
                      () => _historyPage(1, selection: ''),
                    )
                  : widget.patient?['archived'] == true
                  ? null
                  : patientButton(
                      'Create reminder',
                      () => _edit(),
                      icon: Icons.add,
                    ),
            )
          else ...[
            for (final r in reminders!) _row(r),
            if (total > limit) patientPager(page, total, limit, _historyPage),
          ],
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (single) return _historyPanel();
    const bands = ['Overdue', 'Today', 'Upcoming'];
    final groups = [<Json>[], <Json>[], <Json>[]];
    final day = today(), term = search.text.trim().toLowerCase();
    final phone = term.replaceAll(RegExp(r'[+()\s-]'), '');
    for (final p in returns ?? <Json>[]) {
      if (term.isNotEmpty &&
          !p['name'].toString().toLowerCase().contains(term) &&
          !(phone.isNotEmpty && p['phone'].toString().contains(phone)) &&
          !patientID(p['number']).toLowerCase().contains(term))
        continue;
      final cmp = (p['followUp'] as String).compareTo(day);
      groups[cmp < 0
              ? 0
              : cmp == 0
              ? 1
              : 2]
          .add(p);
    }
    final selected =
        filter ??
        [1, 0, 2].firstWhere((i) => groups[i].isNotEmpty, orElse: () => 1);
    final list = groups[selected];
    return PatientSwipe(
      onSwipe: (d) => _switch(selected + d),
      child: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.all(12),
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            Row(
              spacing: 8,
              children: [
                const Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('Follow-ups', style: patientTitle),
                  ),
                ),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _scheduleButton(),
                  ),
                ),
              ],
            ),
            patientSpace,
            patientSearch(search, _search),
            patientSpace,
            if (followError != '')
              patientRetry(followError, _followUps)
            else if (returns == null)
              patientLoading()
            else ...[
              clinicTabs(
                bands,
                selected,
                _switch,
                badge: (index) {
                  final count = groups[index].length;
                  final overdue = index == 0 && count > 0;
                  return Container(
                    decoration: BoxDecoration(
                      color: overdue ? dangerTint : layer,
                      borderRadius: corners,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      '$count',
                      style: patientSmall.copyWith(
                        color: overdue ? dangerInk : ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
              patientSpace,
              if (list.isEmpty)
                panel(
                  child: emptyState(
                    Icons.event_available,
                    term != ''
                        ? 'No matching follow-ups'
                        : selected == 1
                        ? 'No follow-ups today'
                        : 'No ${bands[selected].toLowerCase()} follow-ups',
                    term != ''
                        ? 'Try a different name, number or patient ID.'
                        : 'Set a follow-up date when you record a visit.',
                    action: term != ''
                        ? patientButton('Clear search', () {
                            search.clear();
                            _search('');
                          })
                        : patientButton(
                            'Find a patient',
                            () => _open('/patients'),
                          ),
                  ),
                ),
              for (final p in list.take(visible)) ...[
                _returnCard(p, selected, day),
                patientSpace,
              ],
              if (list.length > visible)
                patientButton(
                  'Show more (${list.length - visible})',
                  () => setState(() => visible += 10),
                ),
            ],
            _footer(),
            patientSpace,
            _historyPanel(),
          ],
        ),
      ),
    );
  }
}

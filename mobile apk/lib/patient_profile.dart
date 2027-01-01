part of 'patients.dart';

class PatientScreen extends StatefulWidget {
  const PatientScreen({super.key, required this.id, required this.query});
  final String id;
  final Map<String, String> query;
  @override
  State<PatientScreen> createState() => _PatientProfileState();
}

class _PatientProfileState extends State<PatientScreen> {
  Json? patient, draft;
  List<Json> visits = [];
  int tab = 0, revision = 0, request = 0;
  bool busy = false, initial = true;
  String error = '';
  final scroll = ScrollController();
  final header = GlobalKey();
  String get path => 'patients/${widget.id}';
  String get code => patientID(patient!['number']);
  bool get archived => patient!['archived'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final ticket = ++request;
    setState(() => error = '');
    try {
      final results = await Future.wait([
        api.get(path),
        api.get('$path/draft'),
      ]);
      if (!mounted || ticket != request) return;
      setState(() {
        patient = results.first['patient'];
        visits = rows(results.first['visits']);
        draft = results.last;
        revision++;
      });
      if (initial) {
        initial = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || archived) return;
          if (widget.query['visit'] == '1')
            _visit();
          else if (widget.query['consent'] == '1')
            _consent();
        });
      }
    } catch (e) {
      if (mounted && ticket == request) setState(() => error = e.toString());
    }
  }

  void _changeTab(int index) {
    if (index == tab || index < 0 || index > 3) return;
    final pinned = header.currentContext?.findRenderObject() as RenderBox?;
    if (pinned != null &&
        pinned.hasSize &&
        scroll.hasClients &&
        scroll.offset > pinned.size.height) {
      scroll.jumpTo(pinned.size.height);
    }
    setState(() => tab = index);
  }

  Future<void> _visit([Json? existing]) async {
    if (archived || busy) return;
    String day = '';
    await openVisit(
      context,
      patient!,
      visits,
      editing: existing,
      onReminder: (value) => day = value,
    );
    if (!mounted) return;
    await _load();
    if (!mounted || day.isEmpty || error.isNotEmpty || archived) return;
    _changeTab(1);
    await scheduleReminder(context, patient!, day);
    if (mounted) await _load();
  }

  Future<void> _resume() async {
    final id = draft?['visitId'];
    final existing = visits.where((v) => v['id'] == id).firstOrNull;
    if (id != null && id != '' && existing == null) {
      toast('Draft visit unavailable. Reload the patient.');
      return;
    }
    await _visit(existing);
  }

  Future<void> _consent() async {
    if (await manageConsent(context, patient!) && mounted) await _load();
  }

  Future<void> _action(String action) async {
    if (busy) return;
    setState(() {
      busy = true;
    });
    try {
      await api.put(path, {...editablePatient(patient!), 'archived': false});
      toast(action);
      if (mounted) await _load();
    } catch (e) {
      if (mounted) toast(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _removeVisit(Json v) async {
    if (archived || busy) return;
    if (!await confirm(
          context,
          'Delete visit?',
          '${patient!['name']} · ${date(v['visitedOn'])}\n${v['complaint']}\n\nThis permanently deletes the visit, its reports, revisions and payments. This cannot be undone. Separately scheduled reminders stay active.',
          action: 'Delete visit',
          danger: true,
        ) ||
        !mounted)
      return;
    setState(() => busy = true);
    try {
      await api.delete('$path/visits/${v['id']}?version=${v['version']}');
      toast('Visit deleted');
      if (mounted) await _load();
    } catch (e) {
      if (mounted) toast(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _menu() async {
    final choice = await sheet<String>(
      context,
      'Patient actions',
      Builder(
        builder: (ctx) => patientColumn([
          if (archived)
            patientButton(
              'Restore',
              () => Navigator.pop(ctx, 'restore'),
              icon: Icons.unarchive_outlined,
            )
          else ...[
            patientButton(
              'Edit',
              () => Navigator.pop(ctx, 'edit'),
              icon: Icons.edit_outlined,
            ),
            patientButton(
              'Manage consent',
              () => Navigator.pop(ctx, 'consent'),
            ),
          ],
          patientButton(
            'Delete patient',
            () => Navigator.pop(ctx, 'delete'),
            icon: Icons.delete_outline,
            danger: true,
          ),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'edit':
        await go(context, '/$path/edit');
        if (mounted) await _load();
      case 'consent':
        await _consent();
      case 'restore':
        if (await confirm(
              context,
              'Restore patient?',
              'This profile will return to your active directory. Cancelled reminders stay cancelled.',
              action: 'Restore profile',
            ) &&
            mounted) {
          await _action('Profile restored');
        }
      case 'delete':
        // Freeze the snapshot before showing confirmation. Do not silently retry a
        // DELETE if another device changes a record while the dialog is open.
        final result = await sheet<bool>(
          context,
          'Delete patient?',
          _DeletePatient(patient!, visits, draft?['version'] ?? 0),
        );
        if (!mounted) return;
        if (result == true) {
          toast('Patient deleted');
          Navigator.of(
            context,
          ).pushNamedAndRemoveUntil('/patients', (r) => false);
        } else {
          await _load();
        }
    }
  }

  void _directory() {
    go(context, '/patients', replace: true);
  }

  Widget _totals() {
    final amounts = patientPayments(visits);
    final cells = {
      'Visits': '${patient!['visitCount']}',
      'Paid': money(amounts.paid / 100),
      'Balance': money(amounts.balance / 100),
    };
    return panel(
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          for (final entry in cells.entries)
            Expanded(
              child: Container(
                decoration: entry.key == 'Visits'
                    ? null
                    : const BoxDecoration(
                        border: Border(left: BorderSide(color: line)),
                      ),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
                child: patientColumn([
                  Text(
                    entry.key,
                    style: patientSmall,
                    textAlign: TextAlign.center,
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(entry.value, style: patientHeading),
                  ),
                ], gap: 2),
              ),
            ),
        ],
      ),
    );
  }

  Widget _summary(Json p) {
    final info =
        '$code · ${age(p['dob'])} yrs · ${p['gender']}${archived ? ' · Archived' : ''}';
    return Padding(
      key: header,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: patientColumn([
        Align(
          alignment: Alignment.centerLeft,
          child: patientButton(
            'Patients',
            _directory,
            icon: Icons.arrow_back,
            plain: true,
            compact: true,
          ),
        ),
        panel(
          child: Row(
            children: [
              Expanded(
                child: patientIdentity(
                  p,
                  large: true,
                  avatarSize: 40,
                  details: info,
                ),
              ),
              patientIcon(
                'More patient actions',
                Icons.more_horiz,
                busy ? null : _menu,
                color: muted,
              ),
            ],
          ),
        ),
        if (!archived)
          patientContactActions(
            p,
            appointment: () async {
              await go(context, '/appointments?patient=${widget.id}');
              if (mounted) await _load();
            },
          ),
        _totals(),
        if (!archived && (draft?['version'] ?? 0) > 0)
          panel(
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: patientColumn([
                    const Text('Consultation draft', style: patientLabel),
                    Text(
                      'Saved ${date(draft!['updatedAt'], true)} · ${(draft!['visitId'] ?? '') == '' ? 'New visit' : 'Correction'}',
                      style: patientSmall,
                    ),
                  ], gap: 4),
                ),
                Flexible(
                  child: patientButton('Resume draft', _resume, compact: true),
                ),
              ],
            ),
          ),
      ]),
    );
  }

  Widget _details(Json p) {
    final channels = [
      if (p['whatsappConsent']) 'WhatsApp',
      if (p['smsConsent']) 'SMS',
    ];
    Widget detail(IconData icon, String text) => Row(
      spacing: 8,
      children: [
        Icon(icon, color: accent, size: 18),
        Expanded(child: Text(text, style: patientSubtle)),
      ],
    );
    Widget item(String label, String value) => Row(
      children: [
        Expanded(child: Text(label, style: patientSmall)),
        Text(value, style: patientSubtle),
      ],
    );
    return patientColumn([
      panel(
        child: patientColumn([
          const Row(
            spacing: 8,
            children: [
              Icon(Icons.person_outline, color: accent, size: 19),
              Expanded(child: Text('Patient details', style: patientHeading)),
            ],
          ),
          detail(Icons.phone_outlined, p['phone']),
          if (p['email'] != '') detail(Icons.email_outlined, p['email']),
          if (p['address'] != '')
            detail(Icons.location_on_outlined, p['address']),
          item('Born', date(p['dob'])),
          item(
            'Blood group',
            p['bloodGroup'] == '' ? 'Unknown' : p['bloodGroup'],
          ),
          item('Registered', date(p['createdAt'])),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'Reminders · ${channels.isEmpty ? 'Off' : channels.join(', ')}',
                style: patientSmall,
              ),
              if (!archived)
                patientButton(
                  'Manage consent',
                  _consent,
                  plain: true,
                  compact: true,
                ),
            ],
          ),
        ]),
      ),
      PatientReminders(
        key: ValueKey(revision),
        patient: p,
        onConsentChanged: _load,
      ),
    ]);
  }

  Widget _payments() {
    final paid = visits.where((v) => (v['totalCharge'] ?? '') != '').toList();
    return panel(
      child: patientColumn([
        const Text('Payments', style: patientHeading),
        if (paid.isEmpty)
          emptyState(
            Icons.currency_rupee,
            'No charges',
            'Charges and payments from saved visits appear here.',
          )
        else ...[
          const Text(
            'Totals include recorded payments only. Unknown payments are excluded from the balance.',
            style: patientSmall,
          ),
          for (final v in paid) ...[
            patientLine,
            Row(
              children: [
                Expanded(
                  child: Text(date(v['visitedOn']), style: patientLabel),
                ),
                if (!archived)
                  patientButton(
                    'Edit payment',
                    () => _visit(v),
                    plain: true,
                    compact: true,
                  ),
              ],
            ),
            Text(v['complaint'], style: patientSubtle),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  'Charge ${money(paise(v['totalCharge']) / 100)}',
                  style: patientSmall,
                ),
                if (v['amountPaid'] == '')
                  const Text('Payment unknown', style: patientSmall)
                else ...[
                  Text(
                    'Paid ${money(paise(v['amountPaid']) / 100)} ${v['paymentMethod']}',
                    style: patientSmall,
                  ),
                  Text(
                    'Balance ${money((paise(v['totalCharge']) - paise(v['amountPaid'])) / 100)}',
                    style: patientLabel,
                  ),
                ],
              ],
            ),
          ],
        ],
      ]),
    );
  }

  Widget _history(Json p) => panel(
    child: patientColumn([
      Row(
        spacing: 7,
        children: [
          const Icon(Icons.history, color: accent, size: 19),
          const Expanded(child: Text('Visit history', style: patientHeading)),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
            decoration: BoxDecoration(
              color: accentTint,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('${visits.length}', style: patientSmall),
          ),
        ],
      ),
      if (visits.isEmpty)
        emptyState(
          Icons.medical_services_outlined,
          'No visits recorded',
          'Save each consultation to build a dated history.',
          action: archived
              ? null
              : patientButton('Start first consultation', _visit),
        ),
      for (final (i, v) in visits.indexed) ...[
        patientLine,
        VisitCard(
          key: ValueKey('${v['id']}:${v['version']}'),
          patient: p,
          visit: v,
          first: i == 0,
          onEdit: () => _visit(v),
          onDelete: () => _removeVisit(v),
        ),
      ],
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final p = patient;
    if (error.isNotEmpty)
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          patientButton(
            'Patients',
            _directory,
            icon: Icons.arrow_back,
            plain: true,
          ),
          patientRetry(error, _load),
        ],
      );
    if (p == null) return patientLoading();
    return AbsorbPointer(
      absorbing: busy,
      child: Column(
        children: [
          if (busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: PatientSwipe(
              onSwipe: (d) => _changeTab(tab + d),
              child: RefreshIndicator(
                onRefresh: _load,
                child: CustomScrollView(
                  controller: scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(child: _summary(p)),
                    PinnedHeaderSliver(
                      child: Container(
                        color: paper,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: clinicTabs(
                          const ['Visits', 'Details', 'Reports', 'Payments'],
                          tab,
                          _changeTab,
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                      sliver: SliverToBoxAdapter(
                        child: switch (tab) {
                          1 => _details(p),
                          2 => ReportGallery(patient: p, visits: visits),
                          3 => _payments(),
                          _ => _history(p),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!archived)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              width: double.infinity,
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: line)),
              ),
              child: patientButton(
                'Record visit',
                busy ? null : _visit,
                icon: Icons.add,
                primary: true,
              ),
            ),
        ],
      ),
    );
  }
}

class _DeletePatient extends StatefulWidget {
  const _DeletePatient(this.patient, this.visits, this.draftVersion);
  final Json patient;
  final List<Json> visits;
  final int draftVersion;
  @override
  State<_DeletePatient> createState() => _DeletePatientState();
}

class _DeletePatientState extends State<_DeletePatient> {
  final input = TextEditingController();
  bool busy = false;
  String error = '';
  String get code => patientID(widget.patient['number']);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> remove() async {
    if (busy || input.text != code) return;
    final p = widget.patient;
    final params = Uri(
      queryParameters: {
        'updatedAt': p['updatedAt'],
        'confirmation': input.text,
        'visitCount': p['visitCount'].toString(),
        'visitVersions': widget.visits
            .fold<int>(0, (n, v) => n + (v['version'] as int))
            .toString(),
        'draftVersion': widget.draftVersion.toString(),
      },
    ).query;
    setState(() {
      busy = true;
      input.clear();
    });
    try {
      await api.delete('patients/${p['id']}?$params');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = e.toString();
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.patient, count = p['visitCount'];
    return PopScope(
      canPop: !busy,
      child: patientColumn([
        Text('${p['name']} · $code', style: patientLabel),
        Text(
          '$count visit${count == 1 ? '' : 's'}${widget.draftVersion > 0 ? ' · Consultation draft' : ''}',
          style: patientSmall,
        ),
        const Text(
          'This permanently deletes the patient profile, photo, all visits, revisions, payments, reports, drafts, linked reminders and appointments.',
          style: patientSubtle,
        ),
        const Text(
          'This cannot be undone.',
          style: TextStyle(color: dangerInk, fontWeight: FontWeight.w600),
        ),
        fieldLabel('Type $code to confirm'),
        TextField(
          controller: input,
          enabled: !busy,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textCapitalization: TextCapitalization.characters,
          onChanged: (_) => setState(() {}),
        ),
        if (error.isNotEmpty) errorBox(error),
        patientButtons([
          patientButton(
            'Keep patient',
            busy ? null : () => Navigator.pop(context, false),
            compact: true,
          ),
          patientButton(
            busy ? 'Deleting…' : 'Delete patient',
            busy || input.text != code || error.isNotEmpty ? null : remove,
            icon: Icons.delete_outline,
            danger: true,
            compact: true,
          ),
        ]),
      ]),
    );
  }
}

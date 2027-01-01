part of 'visits.dart';

String _billing(Json v) {
  final charge = double.tryParse(v['totalCharge'] ?? '');
  final paid = double.tryParse(v['amountPaid'] ?? '');
  if (charge == null) return '';
  if (charge == 0) return 'No charge';
  if (paid == null) return 'Payment unknown';
  if (paid == 0) return 'Unpaid';
  return paid < charge ? 'Part paid' : 'Paid';
}

Map<String, String> _items(Json v) {
  final paid = double.tryParse(v['amountPaid'] ?? ''),
      charge = double.tryParse(v['totalCharge'] ?? '');
  final data = <String, String>{
    'Diagnosis': v['diagnosis'] ?? '',
    'Treatment and medicines': v['treatment'] ?? '',
    'Advice and precautions': v['advice'] ?? '',
    'Clinical notes': v['notes'] ?? '',
    'Follow-up date': (v['followUp'] ?? '') == '' ? '' : date(v['followUp']),
    if (charge != null) 'Total charge': '₹${v['totalCharge']}',
    if (paid != null) 'Paid': '₹${v['amountPaid']} ${v['paymentMethod'] ?? ''}',
    if (paid != null && charge != null)
      'Balance': '₹${(charge - paid).toStringAsFixed(2)}',
  };
  data.removeWhere((k, v) => v.isEmpty);
  return data;
}

Widget _facts(Json visit) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final e in _items(visit).entries) ...[
      _gap,
      Text(e.key, style: _small.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 3),
      Text(e.value, style: const TextStyle(fontSize: 14, color: ink)),
    ],
  ],
);

enum _Document { visitReport, prescription, sharePrescription, printSummary }

Future<void> _visitDocument(
  BuildContext context,
  Json p,
  Json v,
  _Document action,
) async {
  final summary = action == _Document.printSummary;
  final report = action == _Document.visitReport;
  final share = action == _Document.sharePrescription;
  if (share &&
      !await confirm(
        context,
        'Share prescription PDF?',
        'Verify the medicines, dose and instructions for ${p['name']} (${patientID(p['number'])}). Confirm permission to share this PDF. Choose the correct recipient${(p['phone'] ?? '') == '' ? '' : ' · ${p['phone']}'} in WhatsApp before sending.',
        action: 'Open WhatsApp',
      ))
    return;
  if (!context.mounted) return;
  final Json clinic = await api.get('profile');
  if (!context.mounted) return;
  final String name = (clinic['clinicName'] ?? '').isEmpty
      ? 'Clinic'
      : clinic['clinicName'];
  final String logo = clinic['logo'] ?? '';
  final id = patientID(p['number']);
  final title = switch (action) {
    _Document.printSummary => 'Consultation summary',
    _Document.visitReport => 'Consultation report',
    _ => 'Prescription',
  };
  final lines = <String>[
    '$title   /   ${date(v['visitedOn'])}   /   v${v['version']}',
    '# ${p['name']}',
    '$id    ·    DOB ${date(p['dob'])}    ·    ${p['gender']}',
    if (summary || report) ...['# Reason for visit', v['complaint'] ?? ''],
    // The internal printout is the only document that includes private
    // notes and payments. Patient PDFs use an explicit list of fields.
    if (summary) ...[
      for (final e in _items(v).entries) ...['# ${e.key}', e.value],
    ] else ...[
      if ((v['treatment'] ?? '').trim().isNotEmpty) ...[
        report
            ? '# Treatment and medicines'
            : '# Rx   /   Treatment and medicines',
        v['treatment'].toString(),
      ],
      if ((v['advice'] ?? '') != '') ...[
        '# Advice and precautions',
        v['advice'].toString(),
      ],
      if ((v['followUp'] ?? '') != '') ...[
        '# Follow-up date',
        date(v['followUp']),
      ],
      '',
      'Doctor’s signature ___________________',
    ],
  ];
  final pdf = await Native.makePdf(
    name,
    lines,
    logo: logo.isEmpty ? null : base64Decode(logo.split(',').last),
  );
  if (!context.mounted) return;
  if (summary) {
    await Native.printPdf(pdf, 'Consultation summary · $id');
  } else if (share) {
    await Native.sharePrescription(pdf);
  } else {
    await Native.save(
      pdf,
      '${report ? "Visit-report" : "Prescription"}-$id-${v['visitedOn']}-v${v['version']}.pdf',
      'application/pdf',
    );
  }
}

class _DocumentOptions extends StatefulWidget {
  const _DocumentOptions(this.patient, this.visit);
  final Json patient, visit;
  @override
  State<_DocumentOptions> createState() => _DocumentOptionsState();
}

class _DocumentOptionsState extends State<_DocumentOptions> {
  bool busy = false;
  String error = '';
  Future<void> open(_Document action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await _visitDocument(context, widget.patient, widget.visit, action);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.patient, v = widget.visit;
    final hasRx = (v['treatment'] ?? '').trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${p['name']} · ${patientID(p['number'])} · ${date(v['visitedOn'])}',
          style: _label,
        ),
        _gap,
        Text(v['complaint'] ?? ''),
        if (hasRx) Text(v['treatment']),
        if ((v['advice'] ?? '') != '') Text(v['advice']),
        if ((v['followUp'] ?? '') != '')
          Text('Follow-up · ${date(v['followUp'])}'),
        _gap,
        const Text(
          'The report includes the reason for the visit. PDFs exclude the transcript, private notes and payments. Check and sign before sharing.',
          style: _small,
        ),
        _gap,
        if (error.isNotEmpty) errorBox(error),
        if (busy) const LinearProgressIndicator(),
        FilledButton.icon(
          onPressed: busy ? null : () => open(_Document.visitReport),
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('Download visit report PDF'),
        ),
        if (hasRx) ...[
          _gap,
          OutlinedButton.icon(
            onPressed: busy ? null : () => open(_Document.prescription),
            icon: const Icon(Icons.description_outlined, size: 18),
            label: const Text('Download prescription PDF'),
          ),
          _gap,
          OutlinedButton.icon(
            onPressed: busy ? null : () => open(_Document.sharePrescription),
            icon: const Icon(Icons.share_outlined, size: 18),
            label: const Text('Share on WhatsApp'),
          ),
        ],
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class VisitCard extends StatefulWidget {
  const VisitCard({
    super.key,
    required this.patient,
    required this.visit,
    required this.first,
    required this.onEdit,
    required this.onDelete,
  });
  final Json patient, visit;
  final bool first;
  final VoidCallback onEdit, onDelete;
  @override
  State<VisitCard> createState() => _VisitCardState();
}

class _VisitCardState extends State<VisitCard> {
  late bool open = widget.first;
  bool busy = false;
  String error = '';
  Json get p => widget.patient;
  Json get v => widget.visit;
  bool get archived => p['archived'] == true;
  String get path => 'patients/${p['id']}/visits/${v['id']}';
  Future<void> _work(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _versions() async {
    final previous = rows(await api.get('$path/revisions'));
    if (!mounted) return;
    unawaited(
      sheet<void>(
        context,
        'Revision history',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (previous.isEmpty) const Text('No previous versions.'),
            for (final old in previous) ...[
              panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Version ${old['version']} · Saved ${date(old['createdAt'], true)} IST',
                      style: _small,
                    ),
                    Text(
                      '${date(old['visitedOn'])} · ${old['complaint']}',
                      style: _title,
                    ),
                    _facts(old),
                    for (final f in rows(old['attachments']))
                      Text(f['name'], style: _small),
                  ],
                ),
              ),
              _gap,
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _actions() async {
    final selected = await sheet<String>(
      context,
      'Visit actions',
      Builder(
        builder: (ctx) {
          Widget item(IconData icon, String text, {bool danger = false}) =>
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(icon, color: danger ? _red : accent),
                title: Text(
                  text,
                  style: _label.copyWith(color: danger ? _red : accent),
                ),
                onTap: () => Navigator.pop(ctx, text),
              );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${p['name']} · ${date(v['visitedOn'])}', style: _label),
              if (v['version'] > 1) item(Icons.history, 'Revision history'),
              item(Icons.print_outlined, 'Print summary'),
              if (!archived)
                item(Icons.delete_outline, 'Delete visit', danger: true),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    if (selected == 'Delete visit') {
      widget.onDelete();
    }
    if (selected == 'Revision history') await _work(_versions);
    if (selected == 'Print summary')
      await _work(() => _visitDocument(context, p, v, _Document.printSummary));
  }

  @override
  Widget build(BuildContext context) {
    final billing = _billing(v);
    final reports = _reports(p, [v]);
    final link = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      minimumSize: const Size(0, 44),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => open = !open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${date(v['visitedOn'])}${v['version'] > 1 ? ' · Corrected' : ''}',
                        style: _small,
                      ),
                      const SizedBox(height: 3),
                      Text(v['complaint'], style: _title),
                      if (billing.isNotEmpty)
                        Text(
                          '₹${v['totalCharge']} · $billing',
                          style: _small.copyWith(
                            color: billing == 'Paid' ? success : muted,
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: ink,
                ),
              ],
            ),
          ),
        ),
        if (open) ...[
          _facts(v),
          for (final f in reports)
            TextButton.icon(
              style: link.copyWith(alignment: Alignment.centerLeft),
              onPressed: busy
                  ? null
                  : () => _work(() async {
                      final file = await f.read();
                      if (mounted)
                        await Native.save(file, f.name, _mime(f.name));
                    }),
              icon: const Icon(Icons.attach_file, size: 17),
              label: Text(f.name),
            ),
          if (error.isNotEmpty) errorBox(error),
          if (busy) const LinearProgressIndicator(),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 9,
                  children: [
                    if (!archived)
                      TextButton.icon(
                        style: link,
                        onPressed: busy ? null : widget.onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Edit visit'),
                      ),
                    TextButton.icon(
                      style: link,
                      onPressed: busy
                          ? null
                          : () => _work(
                              () => _visitDocument(
                                context,
                                p,
                                v,
                                _Document.visitReport,
                              ),
                            ),
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: const Text('Download visit report PDF'),
                    ),
                    if ((v['treatment'] ?? '').trim().isNotEmpty)
                      TextButton.icon(
                        style: link,
                        onPressed: busy
                            ? null
                            : () => _work(
                                () => _visitDocument(
                                  context,
                                  p,
                                  v,
                                  _Document.prescription,
                                ),
                              ),
                        icon: const Icon(Icons.description_outlined, size: 16),
                        label: const Text('Prescription PDF'),
                      ),
                    if (!archived && (v['treatment'] ?? '').trim().isNotEmpty)
                      TextButton.icon(
                        style: link,
                        onPressed: busy
                            ? null
                            : () => _work(
                                () => _visitDocument(
                                  context,
                                  p,
                                  v,
                                  _Document.sharePrescription,
                                ),
                              ),
                        icon: const Icon(Icons.share_outlined, size: 16),
                        label: const Text('Share on WhatsApp'),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'More visit actions',
                onPressed: busy ? null : _actions,
                icon: const Icon(Icons.more_horiz, color: muted),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

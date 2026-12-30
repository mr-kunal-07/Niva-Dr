import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'core.dart';
import 'visits.dart';
import 'followups.dart';
import 'patient_rules.dart';
import 'patient_widgets.dart';

part 'patient_form.dart';
part 'patient_profile.dart';

class PatientsScreen extends StatefulWidget {
  const PatientsScreen({super.key});
  @override
  State<PatientsScreen> createState() => _PatientsState();
}

class _PatientsState extends State<PatientsScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
  int page = 1, total = 0, request = 0;
  bool archived = false;
  String error = '';
  List<Json>? patients;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    timer?.cancel();
    final ticket = ++request;
    setState(() {
      error = '';
    });
    try {
      final data = await api.get(
        'patients?archived=$archived&page=$page&q=${Uri.encodeQueryComponent(search.text.trim())}',
      );
      if (!mounted || ticket != request) return;
      total = data['total'];
      if (page > 1 && (page - 1) * 12 >= total) {
        page = total == 0 ? 1 : (total / 12).ceil();
        await _load();
        return;
      }
      setState(() => patients = rows(data['patients']));
    } catch (e) {
      if (mounted && ticket == request) setState(() => error = e.toString());
    }
  }

  void _change({int? to, bool? archive, bool debounce = false}) {
    timer?.cancel();
    ++request;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      error = '';
      patients = null;
      archived = archive ?? archived;
      page = to ?? 1;
    });
    if (debounce) {
      timer = Timer(const Duration(milliseconds: 250), _load);
    } else {
      _load();
    }
  }

  Future<void> _open(String path) async {
    FocusScope.of(context).unfocus();
    await go(context, path);
    if (mounted) await _load();
  }

  Widget _entry(Json p) {
    final id = p['id'], name = p['name'], count = p['visitCount'];
    final label =
        '${patientID(p['number'])} · ${age(p['dob'])} yrs${p['gender'] == 'Unspecified' ? '' : ' · ' + p['gender']}\n${p['phone']}';
    return patientColumn([
      patientLine,
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: InkWell(
          onTap: () => _open('/patients/$id'),
          child: Row(
            children: [
              Expanded(
                child: patientIdentity(p, avatarSize: 42, details: label),
              ),
              const Icon(Icons.chevron_right, size: 18, color: ink),
            ],
          ),
        ),
      ),
      Row(
        children: [
          Expanded(
            child: Text(
              count == 0
                  ? 'No visits yet'
                  : '${date(p['lastVisit'])} · $count visit${count == 1 ? '' : 's'}',
              style: patientSmall,
            ),
          ),
          if (!archived) ...[
            patientIcon(
              'Call $name',
              Icons.phone_outlined,
              () => external('tel:${p['phone']}'),
            ),
            patientIcon(
              'WhatsApp $name',
              Icons.chat_bubble_outline,
              () => external(
                'https://wa.me/${p['phone'].toString().replaceAll(RegExp(r'\D'), '')}',
              ),
            ),
            patientIcon(
              'Record visit for $name',
              Icons.medical_services_outlined,
              () => _open('/patients/$id?visit=1'),
            ),
          ] else
            const SizedBox(height: 36),
        ],
      ),
    ], gap: 0);
  }

  Widget _empty() {
    final term = search.text.trim().isNotEmpty;
    return emptyState(
      Icons.people_outline,
      term
          ? 'No matches'
          : archived
          ? 'No archived patients'
          : 'No patients yet',
      term
          ? 'Try a different name, number or patient ID.'
          : archived
          ? 'Archived profiles will appear here.'
          : 'Start by registering your first patient.',
      action: term
          ? patientButton('Clear search', () {
              search.clear();
              _change();
            })
          : archived
          ? patientButton('Show active patients', () => _change(archive: false))
          : patientButton(
              'Add patient',
              () => _open('/patients/new'),
              icon: Icons.add,
            ),
    );
  }

  @override
  Widget build(BuildContext context) => PatientSwipe(
    onSwipe: (d) {
      if (archived != (d > 0)) _change(archive: d > 0);
    },
    child: RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        controller: scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 10),
              child: Text('Patients', style: patientTitle),
            ),
          ),
          PinnedHeaderSliver(
            child: Container(
              color: paper,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    left: BorderSide(color: line),
                    right: BorderSide(color: line),
                    top: BorderSide(color: line),
                  ),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
                ),
                child: patientColumn([
                  patientSearch(search, (_) => _change(debounce: true)),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: 148,
                      child: patientSegments(
                        const ['Active', 'Archived'],
                        archived ? 1 : 0,
                        (i) => _change(archive: i == 1),
                      ),
                    ),
                  ),
                ], gap: 6),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  left: BorderSide(color: line),
                  right: BorderSide(color: line),
                  bottom: BorderSide(color: line),
                ),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(8)),
              ),
              child: error.isNotEmpty
                  ? patientRetry(error, _load)
                  : patients == null
                  ? patientLoading()
                  : patients!.isEmpty
                  ? _empty()
                  : patientColumn([
                      for (final p in patients!) _entry(p),
                      if (total > 12)
                        patientPager(page, total, 12, (n) => _change(to: n)),
                    ], gap: 0),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<bool> manageConsent(BuildContext context, Json patient) async {
  if (patient['archived'] == true) {
    toast('Restore the patient before changing consent.');
    return false;
  }
  return await sheet<bool>(context, 'Manage consent', _Consent(patient)) ??
      false;
}

class _Consent extends StatefulWidget {
  const _Consent(this.patient);
  final Json patient;
  @override
  State<_Consent> createState() => _ConsentState();
}

class _ConsentState extends State<_Consent> {
  late bool whatsapp = widget.patient['whatsappConsent'] == true;
  late bool sms = widget.patient['smsConsent'] == true;
  bool busy = false;
  String error = '';
  Future<void> save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await api.put('patients/${widget.patient['id']}', {
        ...editablePatient(widget.patient),
        'whatsappConsent': whatsapp,
        'smsConsent': sms,
      });
      if (!mounted) return;
      Navigator.pop(context, true);
      toast('Reminder preferences saved');
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = e.toString();
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: patientColumn([
      patientIdentity(
        widget.patient,
        details:
            '${patientID(widget.patient['number'])} · ${widget.patient['phone']}',
      ),
      const Text(
        'Select only the reminder channels this patient approved for this number.',
        style: patientSubtle,
      ),
      Wrap(
        spacing: 6,
        children: [
          InkWell(
            onTap: busy ? null : () => setState(() => whatsapp = !whatsapp),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: whatsapp,
                  onChanged: busy ? null : (v) => setState(() => whatsapp = v!),
                ),
                const Text('WhatsApp'),
              ],
            ),
          ),
          InkWell(
            onTap: busy ? null : () => setState(() => sms = !sms),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: sms,
                  onChanged: busy ? null : (v) => setState(() => sms = v!),
                ),
                const Text('SMS'),
              ],
            ),
          ),
        ],
      ),
      const Text(
        'Withdrawing permission cancels scheduled reminders on that channel.',
        style: patientSmall,
      ),
      if (error.isNotEmpty) errorBox(error),
      patientButtons([
        patientButton('Cancel', busy ? null : () => Navigator.pop(context)),
        patientButton(
          busy ? 'Saving…' : 'Save consent',
          busy ? null : save,
          primary: true,
        ),
      ]),
    ]),
  );
}

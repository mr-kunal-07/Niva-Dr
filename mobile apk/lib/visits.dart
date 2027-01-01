import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import 'core.dart';

part 'visit_history.dart';
part 'visit_conversation.dart';
part 'visit_reports.dart';
part 'visit_scan.dart';
part 'visit_voice.dart';

const _red = danger;
const _small = TextStyle(fontSize: 12.5, height: 1.45, color: muted);
const _title = TextStyle(
  fontSize: 16,
  height: 1.35,
  color: heading,
  fontWeight: FontWeight.w700,
);
const _label = TextStyle(
  fontSize: 14,
  height: 1.35,
  color: ink,
  fontWeight: FontWeight.w600,
);
const _gap = SizedBox(height: 8);
const _space = SizedBox(width: 8);
Widget _heading(String label, VoidCallback? close) => Padding(
  padding: const EdgeInsets.only(left: 16, right: 6),
  child: Row(
    children: [
      Expanded(child: Text(label, style: _title)),
      IconButton(
        tooltip: 'Close',
        onPressed: close,
        icon: const Icon(Icons.close, size: 21, color: muted),
      ),
    ],
  ),
);
const _clinical = {
  'complaint': 'Reason for visit',
  'treatment': 'Treatment and medicines',
  'notes': 'Clinical notes',
  'advice': 'Advice and precautions',
};
const _keys = [
  'complaint',
  'treatment',
  'notes',
  'advice',
  'diagnosis',
  'totalCharge',
  'amountPaid',
  'paymentMethod',
  'visitedOn',
  'followUp',
];

typedef _SavedVisit = ({String reminder, Json? prescription});

Future<void> openVisit(
  BuildContext context,
  Json patient,
  List<Json> visits, {
  Json? editing,
  void Function(String day)? onReminder,
}) async {
  final result = await Navigator.push<_SavedVisit>(
    context,
    MaterialPageRoute<_SavedVisit>(
      fullscreenDialog: true,
      builder: (_) => _Editor(patient, visits, editing),
    ),
  );
  if (context.mounted && result != null) {
    toast(editing == null ? 'Visit recorded' : 'Visit corrected');
    if (result.prescription case final saved?) {
      await sheet<void>(
        context,
        'Prescription ready',
        _PrescriptionOptions(patient, saved),
      );
    }
    if (context.mounted && result.reminder.isNotEmpty)
      onReminder?.call(result.reminder);
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.patient, this.visits, this.editing);
  final Json patient;
  final List<Json> visits;
  final Json? editing;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> with WidgetsBindingObserver {
  String get base => 'patients/${widget.patient['id']}';
  String get draftPath => '$base/draft';
  String get visitId => widget.editing?['id'] ?? '';
  int get visitVersion => widget.editing?['version'] ?? 0;
  final inputs = <String, TextEditingController>{};
  final template = TextEditingController();
  final followForm = GlobalKey<FormState>();
  final files = <_Upload>[];
  final formKeys = <String, GlobalKey>{};
  final expanded = <String>{};
  bool busy = false, loading = true, offer = false, picking = false;
  Json? conflicting;
  Json? tools;
  String status = '', error = '', problem = '', toolError = '', language = 'en';
  bool liveSpeech = true;
  bool reviewedConversation = false;
  int draftVersion = 0;
  Timer? timer;
  Future<void> tail = Future.value();
  String lastSaved = '';
  late final _Voice voice = _Voice(refresh: refresh, apply: applySpeech);
  bool get modified =>
      draftVersion != 0 ||
      status.isNotEmpty ||
      problem.isNotEmpty ||
      files.isNotEmpty;
  int get remaining =>
      _limit - files.fold<int>(0, (s, r) => s + r.bytes.length);
  bool get full => files.length >= 3 || remaining <= 0;

  void refresh() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
    loadTools();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      voice.interrupt();
      if (!loading && !busy && conflicting == null && inputs.isNotEmpty) {
        timer?.cancel();
        persist();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    voice.dispose();
    timer?.cancel();
    for (final c in inputs.values) {
      c.dispose();
    }
    template.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = '';
      conflicting = null;
    });
    try {
      final Json d = await api.get(draftPath);
      // Keep audio on the phone unless the doctor opts into the server.
      liveSpeech = await Native.dictationMode().catchError((_) => true);
      if (!mounted) return;
      draftVersion = d['version'];
      final Json? v = draftVersion > 0 ? d['fields'] : widget.editing;
      if (draftVersion > 0 &&
          (d['visitId'] != visitId || v?['version'] != visitVersion)) {
        conflicting = d;
        return;
      }
      for (final k in _keys) {
        inputs[k] = TextEditingController(
          text: v?[k] ?? (k == 'visitedOn' ? today() : ''),
        );
      }
      if (value('followUp').isNotEmpty) expanded.add('follow');
      if (value('totalCharge').isNotEmpty || value('amountPaid').isNotEmpty)
        expanded.add('payment');
      lastSaved = jsonEncode(snapshot());
      if (draftVersion > 0) status = 'Draft restored';
    } catch (e) {
      error = e.toString();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadTools() async {
    try {
      tools = await api.get('consultation-tools');
      toolError = '';
    } catch (e) {
      toolError = e.toString();
    }
    refresh();
  }

  String value(String key) => inputs[key]!.text;
  Json snapshot() => {
    for (final key in _keys) key: value(key),
    'version': visitVersion,
  };
  void change(String key, String next) {
    if (value(key) != next) inputs[key]!.text = next;
    if (key == 'amountPaid' && (double.tryParse(next) ?? 0) <= 0)
      inputs['paymentMethod']!.clear();
    if (key == 'followUp' && next.compareTo(today()) < 0) offer = false;
    changed();
  }

  void changed() {
    timer?.cancel();
    setState(() {
      status = 'Saving draft…';
      error = '';
    });
    timer = Timer(const Duration(milliseconds: 450), persist);
  }

  // Save requests are serialized because the server gives each write a new
  // version. Closing or signing a visit always waits for the newest write.
  Future<bool> persist() async {
    final fields = snapshot();
    final encoded = jsonEncode(fields);
    final save = tail
        .then((_) async {
          if (!mounted) return false;
          if (encoded != lastSaved) {
            final Json result = await api.put(draftPath, {
              'visitId': visitId,
              'version': draftVersion,
              'fields': fields,
            });
            draftVersion = result['version'];
            lastSaved = encoded;
          }
          if (mounted && jsonEncode(snapshot()) == encoded) {
            setState(() {
              status = draftVersion == 0 ? '' : 'Draft saved';
              problem = '';
            });
          }
          return true;
        })
        .catchError((Object e) {
          if (mounted)
            setState(() {
              problem = 'Draft not saved. $e';
              status = '';
            });
          return false;
        });
    tail = save.then<void>((_) {});
    return save;
  }

  void reveal(String key, String message) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      expanded.add(key);
      error = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = formKeys[key]?.currentContext;
      if (c != null)
        Scrollable.ensureVisible(
          c,
          alignment: .2,
          duration: const Duration(milliseconds: 180),
        );
    });
  }

  bool validate() {
    final day = value('visitedOn'), follow = value('followUp');
    if (!_day(day) ||
        day.compareTo(widget.patient['dob']) < 0 ||
        day.compareTo(today()) > 0) {
      reveal('visit', 'Choose a visit date between birth and today.');
      return false;
    }
    if (value('complaint').trim().isEmpty) {
      reveal('complaint', 'Enter the reason for the visit.');
      return false;
    }
    if (followForm.currentState?.validate() == false ||
        (follow.isNotEmpty && (!_day(follow) || follow.compareTo(day) < 0))) {
      reveal('follow', 'Choose a follow-up date on or after the visit.');
      return false;
    }
    final paid = value('amountPaid'), charge = value('totalCharge');
    if ([paid, charge].any(
      (s) =>
          s.isNotEmpty && !RegExp(r'^[0-9]{1,10}(\.[0-9]{1,2})?$').hasMatch(s),
    )) {
      reveal(
        'payment',
        'Enter non-negative amounts with up to two decimal places.',
      );
      return false;
    }
    if (paid.isNotEmpty &&
        (charge.isEmpty || double.parse(paid) > double.parse(charge))) {
      reveal('payment', 'Amount paid cannot exceed the total charge.');
      return false;
    }
    if ((double.tryParse(paid) ?? 0) > 0 && value('paymentMethod').isEmpty) {
      reveal('payment', 'Select a payment method.');
      return false;
    }
    final issue = _reportError(files);
    if (issue.isNotEmpty) {
      reveal('reports', issue);
      return false;
    }
    return true;
  }

  bool _day(String d) =>
      d.length == 10 &&
      DateTime.tryParse(d)?.toIso8601String().substring(0, 10) == d;

  Future<void> guarded(Future<void> Function() action) async {
    if (busy || picking) return;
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

  Future<void> close() async {
    if (busy || picking) return;
    if (loading || inputs.isEmpty) {
      Navigator.pop(context);
      return;
    }
    if ((files.isNotEmpty || voice.pending) &&
        !await confirm(
          context,
          'Close consultation?',
          'Selected reports and unfinished dictation will be lost. Keep the text draft and close?',
          action: 'Save & close',
        ))
      return;
    if (!mounted) return;
    timer?.cancel();
    voice.cancelAll();
    await guarded(() async {
      final saved = await persist();
      if (!mounted) return;
      if (saved) {
        Navigator.pop(context);
        return;
      }
      if (await confirm(
            context,
            'Draft not saved',
            'Leave without saving your recent changes?',
            action: 'Leave',
            danger: true,
          ) &&
          mounted)
        Navigator.pop(context);
    });
  }

  Future<void> discard() async {
    if (!await confirm(
          context,
          'Discard draft?',
          'Discard this draft and unsaved changes?',
          action: 'Confirm discard',
          danger: true,
        ) ||
        !mounted)
      return;
    timer?.cancel();
    voice.cancelAll();
    await guarded(() async {
      await tail;
      if (draftVersion > 0)
        await api.delete('$draftPath?version=$draftVersion');
      if (!mounted) return;
      if (conflicting != null) {
        await load();
      } else {
        Navigator.pop(context);
      }
    });
  }

  Future<void> submit() async {
    if (busy || picking || voice.pending || !validate()) return;
    timer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    await guarded(() async {
      if (!await persist() || !mounted) return;
      final payload = {
        ...snapshot(),
        'draftVersion': draftVersion,
        'attachments': [for (final f in files) f.json()],
      };
      final saved = visitId.isEmpty
          ? await api.post('$base/visits', payload)
          : await api.put('$base/visits/$visitId', payload);
      if (mounted) {
        final offerPdf =
            reviewedConversation &&
            saved is Json &&
            saved['version'] is int &&
            (saved['treatment'] as String? ?? '').trim().isNotEmpty;
        Navigator.pop<_SavedVisit>(context, (
          reminder: offer && value('followUp').compareTo(today()) >= 0
              ? value('followUp')
              : '',
          prescription: offerPdf ? saved : null,
        ));
      }
    });
  }

  Future<void> conversation() async {
    if (busy || picking || voice.pending) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final approved = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _Conversation(widget.patient, language, {
          for (final key in _clinical.keys) key: value(key),
        }),
      ),
    );
    if (!mounted || approved == null) return;
    // Only explicitly reviewed visit fields enter autosave, never the transcript.
    approved.forEach((key, text) => inputs[key]!.text = text);
    reviewedConversation = true;
    changed();
  }

  void append(Json fields) {
    final updates = <String, String>{};
    for (final key in _clinical.keys) {
      final String s = fields[key] ?? '';
      if (s.isEmpty || value(key) == s) continue;
      final text = [
        value(key),
        s,
      ].where((v) => v.isNotEmpty).join(key == 'complaint' ? ' · ' : '\n');
      if (text.runes.length > 4000) {
        reveal(key, 'Adding this would exceed the field limit.');
        return;
      }
      updates[key] = text;
    }
    if (updates.isEmpty) return;
    updates.forEach((k, s) => inputs[k]!.text = s);
    changed();
  }

  void applySpeech(String key, String text) {
    if (!mounted) return;
    final next = [
      value(key).trim(),
      text.trim(),
    ].where((s) => s.isNotEmpty).join(' ');
    if (text.trim().isEmpty)
      throw const FormatException('No speech detected. Try again.');
    if (next.runes.length > 4000)
      throw const FormatException(
        'Shorten this entry to 4,000 characters or less.',
      );
    change(key, next);
  }

  Future<void> addReports(bool camera) async {
    if (full || picking || busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      picking = true;
      error = '';
    });
    try {
      var incoming = <({String name, Uint8List data})>[];
      if (camera) {
        while (mounted) {
          final photo = await Native.pick(camera: true, reports: true);
          if (!mounted || photo.isEmpty) return;
          final result = await Navigator.push<Uint8List>(
            context,
            MaterialPageRoute<Uint8List>(
              fullscreenDialog: true,
              builder: (_) => _ScanReview(photo.first.bytes, remaining),
            ),
          );
          if (!mounted || result == null) return;
          if (result.isEmpty) continue;
          incoming.add((name: 'Report photo.jpg', data: result));
          break;
        }
      } else {
        final picked = await Native.pick(reports: true);
        incoming = [for (final f in picked) (name: f.name, data: f.bytes)];
      }
      if (!mounted || incoming.isEmpty) return;
      if (files.length + incoming.length > 3 ||
          incoming.fold<int>(0, (n, f) => n + f.data.length) > remaining) {
        reveal('reports', 'Choose up to 3 reports per save, 5 MB combined.');
        return;
      }
      final names = files.map((f) => f.fullName.toLowerCase()).toSet();
      final pending = <_Upload>[];
      for (final f in incoming) {
        final ext = RegExp(
          r'\.(pdf|jpe?g|png)$',
          caseSensitive: false,
        ).firstMatch(f.name)?.group(0)?.toLowerCase();
        if (ext == null || f.data.isEmpty) {
          reveal('reports', 'Choose a non-empty PDF, JPG or PNG.');
          return;
        }
        final raw = String.fromCharCodes(
          f.name
              .substring(0, f.name.length - ext.length)
              .trim()
              .runes
              .take(145),
        );
        final base = raw.isEmpty ? 'Report' : raw;
        var name = base;
        int i = 2;
        while (!names.add('$name$ext'.toLowerCase())) {
          name = '$base ${i++}';
        }
        pending.add(_Upload(f.data, name, ext));
      }
      files.addAll(pending);
    } catch (e) {
      if (mounted) reveal('reports', e.toString());
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Key _key(String k) => formKeys.putIfAbsent(k, GlobalKey.new);
  Widget toggle(
    String key,
    IconData icon,
    String title, [
    String summary = '',
  ]) {
    final open = expanded.contains(key);
    return Material(
      color: open ? accentTint : paper,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: open ? accent : line),
        borderRadius: corners,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() {
          if (open) {
            if (key == 'follow' && followForm.currentState?.validate() == false)
              return;
            expanded.remove(key);
          } else {
            expanded.add(key);
          }
        }),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 17, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: _label.copyWith(color: open ? accent : ink),
                ),
              ),
              if (summary.isNotEmpty)
                Flexible(
                  child: Text(
                    summary,
                    style: _small.copyWith(fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              Icon(
                open ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: accent,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget fold(
    String key,
    IconData icon,
    String title,
    String summary,
    List<Widget> children,
  ) => Column(
    key: _key(key),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      toggle(key, icon, title, summary),
      if (expanded.contains(key)) ...[_gap, ...children],
    ],
  );

  Widget textField(String key) {
    final title = _clinical[key]!;
    final phase = voice.phases[key], recording = phase == 'recording';
    final label = recording ? 'Stop recording' : 'Dictate';
    return Column(
      key: _key(key),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fieldLabel(key == 'complaint' ? '$title *' : title),
        const SizedBox(height: 4),
        TextField(
          controller: inputs[key],
          minLines: key == 'complaint' ? 1 : 2,
          maxLines: key == 'complaint' ? 1 : 6,
          keyboardType: key == 'complaint'
              ? TextInputType.text
              : TextInputType.multiline,
          enableSuggestions: false,
          autocorrect: false,
          maxLength: 4000,
          onChanged: (s) => change(key, s),
          decoration: InputDecoration(
            counterText: '',
            hintText: key == 'complaint'
                ? 'Symptoms or follow-up reason'
                : key == 'treatment'
                ? 'Treatment, dosage and duration'
                : null,
            hintMaxLines: 2,
            // Do not swap Stop for Discard at the same tap target.
            suffixIcon: phase != null && !recording
                ? null
                : IconButton(
                    icon: Icon(
                      recording ? Icons.stop_rounded : Icons.mic_none_outlined,
                      size: 21,
                    ),
                    color: recording ? _red : accent,
                    tooltip: '$label $title',
                    onPressed: busy || picking || !recording && voice.capturing
                        ? null
                        : () {
                            if (recording) {
                              voice.stop();
                            } else {
                              FocusManager.instance.primaryFocus?.unfocus();
                              voice.start(key, language, live: liveSpeech);
                            }
                          },
                  ),
          ),
        ),
        if (phase != null) voice.message(key),
        if (voice.errors[key] != null)
          Text(voice.errors[key]!, style: _small.copyWith(color: _red)),
      ],
    );
  }

  Widget amountField(String key, String label, String hint) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      fieldLabel(label),
      const SizedBox(height: 4),
      TextField(
        controller: inputs[key],
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        maxLength: 13,
        decoration: InputDecoration(hintText: hint, counterText: ''),
        onChanged: (s) => change(key, s),
      ),
    ],
  );
  Widget toolsPanel() {
    final previous = widget.visits
        .where(
          (v) =>
              v['id'] != visitId &&
              v['treatment'] != '' &&
              (v['visitedOn'] as String).compareTo(value('visitedOn')) <= 0,
        )
        .firstOrNull;
    final suggestions = List<String>.from(tools?['suggestions'] ?? []);
    return panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (previous != null)
            TextButton.icon(
              onPressed: () => append({'treatment': previous['treatment']}),
              icon: const Icon(Icons.copy, size: 17),
              label: const Text('Copy previous medicines'),
            ),
          if (toolError.isNotEmpty) ...[
            errorBox(toolError),
            TextButton(onPressed: loadTools, child: const Text('Retry')),
          ],
          if (tools == null && toolError.isEmpty)
            const LinearProgressIndicator(),
          const Text('Templates', style: _title),
          const Text(
            'Append a template to this visit. Review before saving.',
            style: _small,
          ),
          for (final t in rows(tools?['templates']))
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => append(t),
                    child: Text(t['name']),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove template ${t['name']}',
                  icon: const Icon(Icons.delete_outline, color: _red),
                  onPressed: () async {
                    if (await confirm(
                          context,
                          'Delete template?',
                          '${t['name']} will be permanently removed.',
                          action: 'Delete template',
                          danger: true,
                        ) &&
                        mounted) {
                      await guarded(() async {
                        await api.delete('consultation-tools/${t['id']}');
                        await loadTools();
                      });
                    }
                  },
                ),
              ],
            ),
          _gap,
          const Text(
            'Save the four text fields for reuse. Remove patient-specific details first.',
            style: _small,
          ),
          TextField(
            controller: template,
            maxLength: 80,
            decoration: const InputDecoration(
              hintText: 'Template name',
              counterText: '',
            ),
            onChanged: (_) => refresh(),
          ),
          TextButton.icon(
            onPressed: template.text.trim().isEmpty || voice.pending
                ? null
                : () => guarded(() async {
                    await api.post('consultation-tools', {
                      'name': template.text.trim(),
                      for (final k in _clinical.keys) k: value(k),
                    });
                    if (!mounted) return;
                    template.clear();
                    await loadTools();
                  }),
            icon: const Icon(Icons.add),
            label: const Text('Save template'),
          ),
          if (suggestions.isNotEmpty) ...[
            const Text('Frequent medicines', style: _title),
            const Text(
              'Repeated entries from past visits. Check suitability and dose.',
              style: _small,
            ),
            for (final s in suggestions)
              TextButton(
                onPressed: () => append({'treatment': s}),
                child: Text(s),
              ),
          ],
        ],
      ),
    );
  }

  Widget reports() {
    final ready = !picking && !full && !voice.capturing;
    return fold(
      'reports',
      Icons.attach_file,
      'Reports',
      files.isEmpty ? '' : '${files.length} attached',
      [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            OutlinedButton.icon(
              onPressed: ready ? () => addReports(true) : null,
              icon: const Icon(Icons.photo_camera_outlined, size: 17),
              label: const Text('Take report photo'),
            ),
            OutlinedButton.icon(
              onPressed: ready ? () => addReports(false) : null,
              icon: const Icon(Icons.file_upload_outlined, size: 17),
              label: const Text('Upload files'),
            ),
          ],
        ),
        _gap,
        Text(
          'PDF, JPG, PNG · ${files.length} of 3 files · 5 MB total',
          style: _small,
        ),
        if (picking) const LinearProgressIndicator(),
        if (files.isNotEmpty) ...[
          Text(
            '${full ? "Limit reached" : "${(remaining / 1048576).toStringAsFixed(2)} MB left"} · Names are optional',
            style: _small.copyWith(color: accent),
          ),
          for (final (i, file) in files.indexed)
            Padding(
              key: ObjectKey(file),
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Preview ${file.fullName}',
                    padding: EdgeInsets.zero,
                    onPressed: () => _preview(context, [
                      for (final f in files)
                        _Report(f.fullName, '', data: f.bytes),
                    ], i),
                    icon: SizedBox(
                      width: 44,
                      height: 56,
                      child: file.ext == '.pdf'
                          ? _fileIcon(true)
                          : _ImagePreview(bytes: file.bytes, thumb: true),
                    ),
                  ),
                  _space,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        fieldLabel('Report name ${i + 1}'),
                        TextFormField(
                          initialValue: file.name,
                          maxLength: 150,
                          decoration: InputDecoration(
                            hintText: file.initial,
                            counterText: '',
                          ),
                          onChanged: (s) => setState(() {
                            file.name = s;
                            error = '';
                          }),
                        ),
                      ],
                    ),
                  ),
                  _space,
                  Text(file.ext, style: _small),
                  IconButton(
                    onPressed: () => setState(() {
                      files.remove(file);
                      error = '';
                    }),
                    tooltip: 'Remove report ${i + 1}',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: _red,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          const Text(
            'Reports and names are saved with the visit and excluded from drafts.',
            style: _small,
          ),
        ],
      ],
    );
  }

  Widget speechOptions() {
    final auto = language == 'auto';
    final live = liveSpeech && !auto;
    final disabled = voice.capturing || busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ToggleButtons(
              isSelected: [live, !live],
              onPressed: disabled || auto
                  ? null
                  : (i) async {
                      setState(() => liveSpeech = i == 0);
                      try {
                        await Native.dictationMode(liveSpeech);
                      } catch (_) {
                        if (mounted)
                          toast('Dictation mode changed for this visit only.');
                      }
                    },
              borderRadius: BorderRadius.circular(8),
              constraints: const BoxConstraints(minWidth: 68, minHeight: 42),
              textStyle: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              borderColor: stroke,
              selectedBorderColor: accent,
              color: muted,
              selectedColor: accent,
              fillColor: accentTint,
              children: const [Text('TinyASR'), Text('Clinic')],
            ),
            _space,
            Expanded(
              child: _drop(
                language,
                const {'en': 'English (IN)', 'hi': 'हिन्दी', 'auto': 'Auto'},
                disabled ? null : (s) => setState(() => language = s),
                'Speech language',
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          live
              ? 'TinyASR transcribes on this phone. Check medicine names and doses.'
              : auto
              ? 'Auto sends audio to the clinic server. Whisper detects the language.'
              : 'Clinic sends audio to the clinic server for Whisper transcription.',
          style: _small,
        ),
      ],
    );
  }

  Widget body() {
    final day = value('visitedOn'),
        follow = value('followUp'),
        total = value('totalCharge');
    final method = (double.tryParse(value('amountPaid')) ?? 0) > 0;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (problem.isNotEmpty) ...[errorBox(problem), _gap],
          if ((widget.patient['allergies'] ?? '') != '') ...[
            errorBox('Allergies · ${widget.patient['allergies']}'),
            _gap,
          ],
          speechOptions(),
          _gap,
          OutlinedButton.icon(
            onPressed: voice.pending || busy || picking ? null : conversation,
            icon: const Icon(Icons.record_voice_over_outlined, size: 18),
            label: const Text('Record conversation'),
          ),
          if (reviewedConversation)
            const Text(
              'Reviewed fields applied. Save the visit to create the prescription PDF.',
              style: _small,
            ),
          _gap,
          Row(
            key: _key('visit'),
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: dateField(
                  'Visit date *',
                  day,
                  (s) => change('visitedOn', s),
                  min: widget.patient['dob'],
                  max: today(),
                ),
              ),
              _space,
              SizedBox(width: 108, child: toggle('tools', Icons.tune, 'Tools')),
            ],
          ),
          if (expanded.contains('tools')) ...[_gap, toolsPanel()],
          for (final k in _clinical.keys) ...[_gap, textField(k)],
          _gap,
          fold(
            'follow',
            Icons.event_repeat_outlined,
            'Follow-up',
            follow.isEmpty ? '' : date(follow),
            [
              Form(
                key: followForm,
                child: dateField(
                  'Follow-up date',
                  follow,
                  (s) => change('followUp', s),
                  min: _day(day) ? day : widget.patient['dob'],
                  clearable: true,
                ),
              ),
              if (_day(follow) && follow.compareTo(today()) >= 0)
                CheckboxListTile(
                  value: offer,
                  onChanged: (v) => setState(() => offer = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    'Schedule a reminder after saving · ${date(follow)}',
                    style: _label,
                  ),
                ),
            ],
          ),
          _gap,
          fold(
            'payment',
            Icons.currency_rupee,
            'Payment details',
            total.isEmpty ? '' : '₹$total',
            [
              amountField(
                'totalCharge',
                'Total charge (₹)',
                'Amount in rupees',
              ),
              _gap,
              amountField(
                'amountPaid',
                'Amount paid (₹)',
                'Leave blank if unknown',
              ),
              _gap,
              fieldLabel('Payment method'),
              const SizedBox(height: 4),
              _drop(
                value('paymentMethod'),
                const {
                  '': 'Choose method',
                  'Cash': 'Cash',
                  'UPI': 'UPI',
                  'Card': 'Card',
                  'Bank transfer': 'Bank transfer',
                },
                method ? (s) => change('paymentMethod', s) : null,
                'Payment method',
              ),
            ],
          ),
          _gap,
          reports(),
          _gap,
          Text(
            'Review medicines, doses and payments before saving.${visitId.isEmpty ? '' : ' Changes create a revision. Existing reminders stay unchanged.'}',
            style: _small,
          ),
        ],
      ),
    );
  }

  Widget footer() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: line)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: Row(
        children: [
          if (modified)
            IconButton(
              tooltip: 'More visit actions',
              onPressed: busy || picking
                  ? null
                  : () async {
                      final selected = await sheet<bool>(
                        context,
                        'Visit actions',
                        Builder(
                          builder: (ctx) => TextButton.icon(
                            onPressed: () => Navigator.pop(ctx, true),
                            icon: const Icon(Icons.delete_outline, color: _red),
                            label: const Text(
                              'Discard draft',
                              style: TextStyle(color: _red),
                            ),
                          ),
                        ),
                      );
                      if (mounted && selected == true) discard();
                    },
              icon: const Icon(Icons.more_horiz, color: muted),
            ),
          Flexible(
            flex: modified ? 5 : 3,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 9),
              ),
              onPressed: busy || picking ? null : close,
              child: Text(
                modified ? 'Save & close' : 'Cancel',
                textAlign: TextAlign.center,
                maxLines: 2,
              ),
            ),
          ),
          _space,
          Expanded(
            flex: 7,
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 7),
              ),
              onPressed: busy || picking || voice.pending ? null : submit,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (MediaQuery.sizeOf(context).width > 350) ...[
                    const Icon(Icons.check, size: 18),
                    _space,
                  ],
                  Flexible(
                    child: Text(
                      busy
                          ? 'Saving…'
                          : visitId.isEmpty
                          ? 'Save visit'
                          : 'Save correction',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget conflict() {
    final Json v = conflicting!['fields'];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'One draft can be saved per patient. Close and choose Resume draft on the profile, or discard this draft to continue.',
          ),
          _gap,
          Text('${date(v['visitedOn'])} · ${v['complaint']}', style: _title),
          _facts(v),
          _gap,
          errorBox(error),
          OutlinedButton(
            onPressed: busy ? null : close,
            child: const Text('Keep draft'),
          ),
          TextButton(
            onPressed: busy ? null : discard,
            child: const Text('Discard draft', style: TextStyle(color: _red)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.patient;
    final viewport = MediaQuery.of(context);
    final available =
        viewport.size.height -
        viewport.padding.vertical -
        viewport.viewInsets.bottom;
    final keyboard = viewport.viewInsets.bottom > 0;
    final compact = keyboard && available < 320;
    final minimal = keyboard && available < 190;
    return PopScope<_SavedVisit>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) close();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              if (!compact || loading || inputs.isEmpty)
                _heading(
                  conflicting != null
                      ? 'Another draft exists'
                      : visitId.isEmpty
                      ? 'Record visit'
                      : 'Edit visit',
                  busy || picking ? null : close,
                ),
              if (loading)
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (conflicting != null)
                Expanded(child: conflict())
              else if (inputs.isEmpty)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        errorBox(error),
                        TextButton(onPressed: load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              else ...[
                if (compact)
                  Padding(
                    padding: const EdgeInsets.only(left: 14, top: 2, bottom: 2),
                    child: Text(
                      '${p['name']} · ${patientID(p['number'])}',
                      style: _small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${p['name']} · ${patientID(p['number'])}',
                                style: _label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (status.isNotEmpty || problem.isNotEmpty)
                                Text(
                                  problem.isEmpty ? status : 'Draft not saved',
                                  style: _small.copyWith(
                                    color: problem.isEmpty ? success : _red,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: busy || picking,
                    child: body(),
                  ),
                ),
                if (error.isNotEmpty && !minimal)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 78),
                    child: SingleChildScrollView(child: errorBox(error)),
                  ),
                if (!minimal) footer(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Widget _drop(
  String selected,
  Map<String, String> values,
  ValueChanged<String>? onChanged,
  String label,
) => Semantics(
  label: label,
  child: DropdownButtonFormField<String>(
    key: ValueKey(selected),
    isExpanded: true,
    initialValue: values.containsKey(selected) ? selected : null,
    style: selectionText,
    borderRadius: corners,
    decoration: const InputDecoration(
      contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 10),
    ),
    items: [
      for (final e in values.entries)
        DropdownMenuItem(
          value: e.key,
          child: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: onChanged == null
        ? null
        : (s) {
            if (s != null) onChanged(s);
          },
  ),
);

part of 'patients.dart';

class PatientFormScreen extends StatefulWidget {
  const PatientFormScreen({super.key, this.patient, required this.query});
  final Json? patient;
  final Map<String, String> query;
  @override
  State<PatientFormScreen> createState() => _PatientFormState();
}

class _PatientFormState extends State<PatientFormScreen> {
  final form = GlobalKey<FormState>();
  final scroll = ScrollController();
  late final fields = editablePatient(widget.patient);
  late final phone = TextEditingController(text: displayPhone(fields['phone']));
  List<Json> shared = [];
  Timer? timer;
  String error = '', next = '';
  Uint8List? photo;
  bool remove = false, busy = false;
  int lookup = 0;
  bool get editing => widget.patient != null;
  bool get appointment => widget.query.containsKey('appointment');
  bool get linkBooking => widget.query['linkBooking'] == '1';
  bool get walkIn => widget.query.containsKey('walkin');

  String displayPhone(String value) =>
      value.startsWith('+91') ? value.substring(3) : value;
  @override
  void initState() {
    super.initState();
    _checkShared();
  }

  @override
  void dispose() {
    timer?.cancel();
    phone.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _checkShared() {
    timer?.cancel();
    final ticket = ++lookup;
    final value = fields['phone'];
    if (!validPatientPhone(value)) return;
    timer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final data = await api.get(
          'patients?q=${Uri.encodeQueryComponent(value)}&limit=5',
        );
        if (mounted && ticket == lookup)
          setState(
            () => shared = rows(data['patients'])
                .where(
                  (p) =>
                      p['id'] != widget.patient?['id'] && p['phone'] == value,
                )
                .toList(),
          );
      } catch (_) {
        /* An optional duplicate hint must not prevent registration. */
      }
    });
  }

  void _setPhone(String value) {
    final formatted = patientPhone(value);
    final text = displayPhone(formatted);
    if (text != value)
      phone.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    setState(() {
      fields['phone'] = formatted;
      shared = [];
    });
    _checkShared();
  }

  Future<void> _choosePhoto() async {
    final camera = await sheet<bool>(
      context,
      'Patient photo',
      Builder(
        builder: (ctx) => patientColumn([
          patientButton(
            'Take photo',
            () => Navigator.pop(ctx, true),
            icon: Icons.photo_camera_outlined,
          ),
          patientButton(
            'Choose photo',
            () => Navigator.pop(ctx, false),
            icon: Icons.image_outlined,
          ),
        ]),
      ),
    );
    if (camera == null || !mounted) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final files = await Native.pick(camera: camera);
      if (!mounted || files.isEmpty) return;
      final f = files.first;
      if (![
        'image/png',
        'image/jpeg',
        'image/webp',
        'image/jpg',
      ].contains(f.mime.toLowerCase())) {
        throw const FormatException('Choose a JPG, PNG or WebP patient photo.');
      }
      if (f.bytes.length > 10 * 1024 * 1024)
        throw const FormatException('Choose a photo up to 10 MB.');
      final jpeg = await Native.resize(f.bytes, 512);
      if (jpeg.isEmpty || jpeg.length > 512 * 1024)
        throw const FormatException(
          'Could not prepare this photo. Choose another image.',
        );
      if (mounted)
        setState(() {
          photo = jpeg;
          remove = false;
        });
    } catch (e) {
      if (mounted) _showError(e is FormatException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _showError(String message) {
    setState(() => error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients)
        scroll.animateTo(
          scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.ease,
        );
    });
  }

  Future<void> _save() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    if (!form.currentState!.validate()) return;
    final dob = fields['dob'] as String;
    final parsed = DateTime.tryParse(dob);
    if (parsed == null ||
        parsed.toIso8601String().substring(0, 10) != dob ||
        dob.compareTo('1900-01-01') < 0 ||
        dob.compareTo(today()) > 0) {
      _showError('Enter a valid date of birth between 1900 and today.');
      return;
    }
    setState(() {
      error = '';
      busy = true;
    });
    final payload = {
      ...fields,
      if (editing && fields['phone'] != widget.patient!['phone']) ...{
        'smsConsent': false,
        'whatsappConsent': false,
      },
      if (photo != null)
        'photo': 'data:image/jpeg;base64,${base64Encode(photo!)}'
      else if (remove)
        'photo': '',
    };
    try {
      final Json saved = editing
          ? await api.put('patients/${widget.patient!['id']}', payload)
          : await api.post('patients', payload);
      if (!mounted) return;
      if (linkBooking && !editing) {
        toast('Patient registered · ${patientID(saved['number'])}');
        Navigator.pop(context, saved);
      } else if (editing) {
        toast('Patient updated');
        Navigator.pop(context, true);
      } else {
        final id = saved['id'];
        final queue = walkIn || next == 'queue';
        final to = queue || appointment
            ? '/appointments?patient=$id${queue ? '&walkin=1' : ''}'
            : '/patients/$id${next == 'visit' ? '?visit=1' : ''}';
        toast('Patient registered · ${patientID(saved['number'])}');
        unawaited(go(context, to, replace: true));
      }
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        _showError(e.toString());
      }
    }
  }

  void _back() {
    if (busy) return;
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      go(
        context,
        editing ? '/patients/${widget.patient!['id']}' : '/patients',
        replace: true,
      );
    }
  }

  Widget _text(
    String key,
    String label,
    String hint,
    int max, {
    TextInputType? keyboard,
  }) => patientColumn([
    fieldLabel(label),
    TextFormField(
      initialValue: fields[key],
      maxLength: max,
      keyboardType: keyboard,
      enableIMEPersonalizedLearning: false,
      enableSuggestions: false,
      autocorrect: false,
      textCapitalization: key == 'name'
          ? TextCapitalization.words
          : TextCapitalization.none,
      textInputAction: key == 'address'
          ? TextInputAction.done
          : TextInputAction.next,
      style: const TextStyle(fontSize: 15, color: ink),
      decoration: InputDecoration(
        counterText: '',
        hintText: hint,
        errorMaxLines: 3,
      ),
      validator: (s) {
        final v = s?.trim() ?? '';
        if (key == 'name' && v.isEmpty) return 'Enter a name.';
        if (key == 'email' &&
            v.isNotEmpty &&
            !RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(v))
          return 'Check the email address.';
        return null;
      },
      onChanged: (v) => fields[key] = v,
    ),
  ], gap: 4);

  Widget _mobile() => patientColumn([
    fieldLabel('Mobile number *'),
    TextFormField(
      controller: phone,
      keyboardType: TextInputType.phone,
      maxLength: 24,
      textInputAction: TextInputAction.next,
      onChanged: _setPhone,
      enableIMEPersonalizedLearning: false,
      enableSuggestions: false,
      autocorrect: false,
      style: const TextStyle(fontSize: 15, color: ink),
      decoration: InputDecoration(
        counterText: '',
        hintText: '10-digit number',
        errorMaxLines: 2,
        prefixIconConstraints: const BoxConstraints(minHeight: 42),
        prefixIcon: (fields['phone'] as String).startsWith('+91')
            ? Container(
                width: 46,
                alignment: Alignment.center,
                margin: const EdgeInsets.only(right: 10),
                decoration: const BoxDecoration(
                  color: paper,
                  border: Border(right: BorderSide(color: line)),
                  borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(8),
                  ),
                ),
                child: const Text(
                  '+91',
                  style: TextStyle(
                    color: accent,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : null,
      ),
      validator: (_) => validPatientPhone(fields['phone'])
          ? null
          : 'Enter 10 digits or include the international code.',
    ),
  ], gap: 4);

  Widget _select(String key, String label, List<String> options) =>
      patientChoice(
        fields[key],
        {for (final x in options) x: x.isEmpty ? 'Unknown' : x},
        (v) => setState(() => fields[key] = v),
        label: label,
      );
  Widget _portrait() {
    final has =
        photo != null || (!remove && widget.patient?['hasPhoto'] == true);
    return Row(
      spacing: 12,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(
            dimension: 64,
            child: photo != null
                ? Image.memory(photo!, fit: BoxFit.cover)
                : has
                ? avatar(widget.patient!, size: 64)
                : Container(
                    decoration: BoxDecoration(
                      color: accentTint,
                      borderRadius: corners,
                      border: Border.all(color: line),
                    ),
                    child: const Icon(
                      Icons.person_outline,
                      size: 34,
                      color: accent,
                    ),
                  ),
          ),
        ),
        Expanded(
          child: patientColumn([
            fieldLabel('Patient photo'),
            Row(
              children: [
                Flexible(
                  child: patientButton(
                    has ? 'Replace photo' : 'Upload photo',
                    _choosePhoto,
                    icon: has
                        ? Icons.upload_outlined
                        : Icons.photo_camera_outlined,
                    compact: true,
                  ),
                ),
                if (has)
                  patientIcon(
                    'Remove photo',
                    Icons.delete_outline,
                    () => setState(() {
                      remove = true;
                      photo = null;
                    }),
                    color: dangerInk,
                  ),
              ],
            ),
            const Text('JPG, PNG or WebP · Up to 10 MB', style: patientSmall),
          ], gap: 4),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = editing
        ? 'Save changes'
        : next == 'visit'
        ? 'Register & record visit'
        : next == 'queue'
        ? 'Register & queue'
        : 'Register patient';
    final reset =
        editing &&
        fields['phone'] != widget.patient!['phone'] &&
        (widget.patient!['smsConsent'] || widget.patient!['whatsappConsent']);
    final step = patientChoice(next, const {
      '': 'Open patient profile',
      'visit': 'Record visit',
      'queue': 'Add to walk-in queue',
    }, (v) => setState(() => next = v));
    return PopScope(
      canPop: !busy,
      child: AbsorbPointer(
        absorbing: busy,
        child: Form(
          key: form,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                  controller: scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    Row(
                      children: [
                        patientIcon(
                          'Back',
                          Icons.arrow_back,
                          _back,
                          color: muted,
                        ),
                        Expanded(
                          child: Text(
                            editing ? 'Edit patient' : 'Add patient',
                            style: patientTitle,
                          ),
                        ),
                        if (editing)
                          Text(
                            patientID(widget.patient!['number']),
                            style: patientSmall,
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    panel(
                      child: patientColumn([
                        const Row(
                          spacing: 6,
                          children: [
                            Icon(Icons.person_outline, color: accent, size: 19),
                            Expanded(
                              child: Text(
                                'Personal details',
                                style: patientHeading,
                              ),
                            ),
                          ],
                        ),
                        _text(
                          'name',
                          'Full name *',
                          'Patient’s full name',
                          120,
                          keyboard: TextInputType.name,
                        ),
                        _mobile(),
                        if (shared.isNotEmpty)
                          patientNotice(
                            'This number is also used by the patients below. Check before creating another record.',
                            extra: patientColumn([
                              for (final p in shared)
                                patientButton(
                                  '${p['name']} (${patientID(p['number'])})',
                                  () async {
                                    await go(context, '/patients/${p['id']}');
                                    if (mounted) {
                                      setState(() => shared = []);
                                      _checkShared();
                                    }
                                  },
                                  plain: true,
                                ),
                            ], gap: 0),
                          ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            Expanded(
                              flex: 11,
                              child: dateField(
                                'Date of birth *',
                                fields['dob'],
                                (d) => setState(() => fields['dob'] = d),
                                min: '1900-01-01',
                                max: today(),
                              ),
                            ),
                            Expanded(
                              flex: 9,
                              child: _select('gender', 'Gender', const [
                                'Unspecified',
                                'Female',
                                'Male',
                                'Other',
                              ]),
                            ),
                          ],
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            Expanded(
                              flex: 11,
                              child: _text(
                                'email',
                                'Email address',
                                'Optional',
                                254,
                                keyboard: TextInputType.emailAddress,
                              ),
                            ),
                            Expanded(
                              flex: 9,
                              child:
                                  _select('bloodGroup', 'Blood group', const [
                                    '',
                                    'A+',
                                    'A-',
                                    'B+',
                                    'B-',
                                    'O+',
                                    'O-',
                                    'AB+',
                                    'AB-',
                                  ]),
                            ),
                          ],
                        ),
                        _text(
                          'address',
                          'Address',
                          'Street, locality and city',
                          1000,
                          keyboard: TextInputType.streetAddress,
                        ),
                        patientLine,
                        _portrait(),
                        if (reset)
                          patientNotice(
                            'Changing the phone number cancels scheduled reminders. Record fresh permission on the patient profile.',
                          ),
                      ]),
                    ),
                    patientSpace,
                    if (!editing &&
                        !walkIn &&
                        !appointment &&
                        !linkBooking) ...[
                      LayoutBuilder(
                        builder: (ctx, c) => c.maxWidth < 390
                            ? patientColumn([
                                fieldLabel('After registration'),
                                step,
                              ], gap: 4)
                            : Row(
                                spacing: 8,
                                children: [
                                  fieldLabel('After registration'),
                                  Expanded(child: step),
                                ],
                              ),
                      ),
                      patientSpace,
                    ],
                    if (error.isNotEmpty) ...[errorBox(error), patientSpace],
                  ],
                ),
              ),
              Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: line)),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    patientButton('Cancel', busy ? null : _back),
                    Flexible(
                      child: patientButton(
                        busy ? 'Please wait…' : label,
                        busy ? null : _save,
                        icon: Icons.arrow_forward,
                        primary: true,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'core.dart';

const warningInk = Color(0xffa3491f);
const dangerInk = Color(0xffaa352f);
const patientTitle = TextStyle(
  fontSize: 20,
  height: 1.25,
  fontWeight: FontWeight.w700,
  color: ink,
  letterSpacing: -.5,
);
const patientHeading = TextStyle(
  fontSize: 16,
  height: 1.3,
  fontWeight: FontWeight.w700,
  color: ink,
);
const patientLabel = TextStyle(
  fontSize: 14,
  height: 1.35,
  fontWeight: FontWeight.w600,
  color: ink,
);
const patientSmall = TextStyle(fontSize: 12.5, height: 1.4, color: muted);
const patientSubtle = TextStyle(fontSize: 13, height: 1.4, color: ink);
const patientSpace = SizedBox(height: 10);
const patientLine = Divider(color: line, height: 1, thickness: 1);

Widget patientColumn(List<Widget> items, {double gap = 10}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  spacing: gap,
  children: items,
);

Widget patientButton(
  String label,
  VoidCallback? onPressed, {
  IconData? icon,
  bool primary = false,
  bool danger = false,
  bool plain = false,
  bool compact = false,
}) {
  final content = FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (icon != null) Icon(icon, size: 17),
        Text(
          label,
          style: TextStyle(
            fontSize: compact ? 12.5 : 14,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
      ],
    ),
  );
  final style = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled)
          ? null
          : danger
          ? dangerInk
          : primary
          ? Colors.white
          : plain
          ? green
          : ink,
    ),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(
        horizontal: plain
            ? 4
            : compact
            ? 8
            : 12,
        vertical: 6,
      ),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  );
  return plain
      ? TextButton(onPressed: onPressed, style: style, child: content)
      : primary
      ? FilledButton(onPressed: onPressed, style: style, child: content)
      : OutlinedButton(onPressed: onPressed, style: style, child: content);
}

Widget patientIcon(
  String label,
  IconData icon,
  VoidCallback? action, {
  Color color = green,
}) => IconButton(
  tooltip: label,
  icon: Icon(icon, size: 19),
  color: color,
  onPressed: action,
  constraints: const BoxConstraints.tightFor(width: 44, height: 44),
  style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
);

Widget patientButtons(List<Widget> actions, {double spacing = 8}) => Row(
  spacing: spacing,
  children: [for (final action in actions) Expanded(child: action)],
);

Widget patientNotice(String message, {Widget? extra}) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  decoration: BoxDecoration(
    color: const Color(0xfffff7e7),
    borderRadius: BorderRadius.circular(8),
  ),
  child: patientColumn([
    Text(message, style: patientSubtle.copyWith(color: warningInk)),
    ?extra,
  ], gap: 5),
);

Widget patientPager(
  int page,
  int total,
  int limit,
  ValueChanged<int> change,
) => Row(
  mainAxisAlignment: MainAxisAlignment.end,
  children: [
    Expanded(
      child: Text(
        '${(page - 1) * limit + 1}–${(page * limit).clamp(1, total)} of $total',
        style: patientSmall,
      ),
    ),
    patientIcon(
      'Previous page',
      Icons.chevron_left,
      page == 1 ? null : () => change(page - 1),
    ),
    patientIcon(
      'Next page',
      Icons.chevron_right,
      page * limit >= total ? null : () => change(page + 1),
    ),
  ],
);

Widget patientRetry(String error, VoidCallback retry) => patientColumn([
  errorBox(error),
  patientButton('Try again', retry, icon: Icons.refresh),
]);

Widget patientLoading() => const Padding(
  padding: EdgeInsets.all(24),
  child: Center(
    child: SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(strokeWidth: 2.4, color: green),
    ),
  ),
);

Widget patientSearch(
  TextEditingController controller,
  ValueChanged<String> search, {
  String hint = 'Search name, mobile or patient ID',
}) => TextField(
  controller: controller,
  onChanged: search,
  onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
  maxLength: 120,
  autocorrect: false,
  enableSuggestions: false,
  enableIMEPersonalizedLearning: false,
  textInputAction: TextInputAction.search,
  style: const TextStyle(fontSize: 15, color: ink),
  decoration: InputDecoration(
    counterText: '',
    hintText: hint,
    contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
    isDense: true,
    prefixIcon: const Icon(Icons.search, size: 20, color: muted),
    prefixIconConstraints: const BoxConstraints.tightFor(width: 40, height: 44),
    suffixIcon: controller.text.isEmpty
        ? null
        : patientIcon('Clear search', Icons.clear, () {
            controller.clear();
            search('');
          }),
  ),
);

Widget patientSegments(
  List<String> labels,
  int selected,
  ValueChanged<int> change, {
  List<int>? counts,
}) => Container(
  padding: const EdgeInsets.all(3),
  decoration: BoxDecoration(
    color: const Color(0xffe9f2ef),
    borderRadius: BorderRadius.circular(8),
  ),
  child: Row(
    children: List.generate(labels.length, (index) {
      final active = selected == index;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: active ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              boxShadow: active
                  ? const [
                      BoxShadow(
                        color: Color(0x12123322),
                        blurRadius: 5,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: InkWell(
              onTap: () => change(index),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 44,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Text(
                        labels[index],
                        style: TextStyle(
                          color: active ? green : const Color(0xff435f59),
                          fontSize: counts != null ? 12.5 : 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (counts != null)
                        Container(
                          decoration: BoxDecoration(
                            color: index == 0
                                ? const Color(0xfffce5df)
                                : const Color(0xffd8eae4),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          child: Text(
                            '${counts[index]}',
                            style: TextStyle(
                              color: index == 0
                                  ? const Color(0xff933622)
                                  : green,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }),
  ),
);

class PatientSwipe extends StatefulWidget {
  const PatientSwipe({super.key, required this.child, required this.onSwipe});
  final Widget child;
  final ValueChanged<int> onSwipe;
  @override
  State<PatientSwipe> createState() => _PatientSwipeState();
}

class _PatientSwipeState extends State<PatientSwipe> {
  double dx = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: (_) => dx = 0,
    onHorizontalDragUpdate: (e) => dx += e.delta.dx,
    onHorizontalDragEnd: (e) {
      if (dx.abs() >= 50 || (e.primaryVelocity ?? 0).abs() > 425) {
        widget.onSwipe(dx < 0 ? 1 : -1);
      }
    },
    child: widget.child,
  );
}

Widget patientChoice(
  String value,
  Map<String, String> choices,
  ValueChanged<String> onChanged, {
  String? label,
}) => patientColumn([
  if (label != null) fieldLabel(label),
  InputDecorator(
    decoration: const InputDecoration(
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isDense: true,
        isExpanded: true,
        icon: const Icon(Icons.keyboard_arrow_down, size: 20, color: ink),
        borderRadius: BorderRadius.circular(8),
        style: const TextStyle(fontSize: 15, color: ink),
        onChanged: (next) {
          if (next != null) onChanged(next);
        },
        selectedItemBuilder: (context) => [
          for (final text in choices.values)
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(text)),
            ),
        ],
        items: [
          for (final c in choices.entries)
            DropdownMenuItem(value: c.key, child: Text(c.value)),
        ],
      ),
    ),
  ),
], gap: 5);

Widget patientContactActions(
  Json p, {
  String? whatsappText,
  VoidCallback? appointment,
}) {
  final compact = appointment != null;
  final number = (p['phone'] as String).replaceAll(RegExp(r'\D'), '');
  final url =
      'https://wa.me/$number' +
      (whatsappText == null
          ? ''
          : '?text=' + Uri.encodeComponent(whatsappText));
  return Row(
    spacing: 6,
    children: [
      Expanded(
        flex: compact ? 8 : 1,
        child: patientButton(
          'Call',
          () => external('tel:${p['phone']}'),
          icon: Icons.phone_outlined,
          compact: compact,
        ),
      ),
      Expanded(
        flex: compact ? 11 : 1,
        child: patientButton(
          'WhatsApp',
          () => external(url),
          icon: Icons.chat_bubble_outline,
          compact: compact,
        ),
      ),
      if (appointment != null)
        Expanded(
          flex: 13,
          child: patientButton(
            'Appointment',
            appointment,
            icon: Icons.event_outlined,
            compact: true,
          ),
        ),
    ],
  );
}

Widget patientIdentity(
  Json p, {
  VoidCallback? onTap,
  String? details,
  bool large = false,
  double avatarSize = 34,
}) => InkWell(
  borderRadius: BorderRadius.circular(8),
  onTap: onTap,
  child: Row(
    spacing: 10,
    children: [
      avatar(p, size: avatarSize),
      Expanded(
        child: patientColumn([
          Text(p['name'], style: large ? patientTitle : patientLabel),
          Text(details ?? patientID(p['number']), style: patientSmall),
        ], gap: 2),
      ),
    ],
  ),
);

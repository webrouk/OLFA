import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/localization/bidi_text.dart';
import '../../../core/localization/generated/app_localizations.dart';
import '../../../core/theme/olfa_colors.dart';
import '../../../core/theme/olfa_spacing.dart';
import '../../../core/theme/olfa_typography.dart';
import '../../../core/widgets/olfa_widgets.dart';
import '../../../shared/models/models.dart';

/// What the attach menu can add (v0.66).
enum AttachChoice { gallery, camera, document, location, contact, bank }

/// The attach menu: six boxes side by side (three per row), each an icon in a
/// rounded square with its name underneath.
Future<AttachChoice?> showAttachMenu(BuildContext context) => showModalBottomSheet<AttachChoice>(
      context: context,
      useSafeArea: true,
      builder: (c) => const _AttachMenu(),
    );

class _AttachMenu extends StatelessWidget {
  const _AttachMenu();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final items = [
      (AttachChoice.gallery, Icons.photo_library_outlined, l.attachGallery),
      (AttachChoice.camera, Icons.photo_camera_outlined, l.attachCameraShort),
      (AttachChoice.document, Icons.description_outlined, l.attachDocument),
      (AttachChoice.location, Icons.location_on_outlined, l.shareLocation),
      (AttachChoice.contact, Icons.person_outline_rounded, l.shareContact),
      (AttachChoice.bank, Icons.account_balance_outlined, l.shareBank),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.attachTitle, style: context.type.h3),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.05,
          children: [for (final (choice, icon, label) in items) _AttachTile(icon: icon, label: label, onTap: () => Navigator.pop(context, choice))],
        ),
      ]),
    );
  }
}

class _AttachTile extends StatelessWidget {
  const _AttachTile({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: OlfaColors.white,
          shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(18), side: const BorderSide(color: OlfaColors.gray, width: 1.2)),
          child: InkWell(
            borderRadius: OlfaRadius.all(18),
            onTap: onTap,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(14)),
                child: Icon(icon, color: OlfaColors.white, size: 23),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(label, maxLines: 2, textAlign: TextAlign.center, style: context.type.caption.copyWith(color: OlfaColors.black, fontWeight: FontWeight.w600, height: 1.2)),
              ),
            ]),
          ),
        ),
      );
}

/// The form for one kind of shared item; returns what to send (null = cancelled).
Future<ChatShare?> showShareForm(BuildContext context, AttachChoice kind) => showModalBottomSheet<ChatShare>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: _ShareForm(kind: kind),
      ),
    );

class _ShareForm extends StatefulWidget {
  const _ShareForm({required this.kind});
  final AttachChoice kind;
  @override
  State<_ShareForm> createState() => _ShareFormState();
}

class _ShareFormState extends State<_ShareForm> {
  final _a = TextEditingController(), _b = TextEditingController(), _c = TextEditingController(), _d = TextEditingController();
  Position? _pos;
  bool _locating = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_a, _b, _c, _d]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _locate() async {
    final l = AppLocalizations.of(context);
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw l.shareLocationOff;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) throw l.shareLocationDenied;
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 12)));
      if (mounted) setState(() => _pos = p);
    } catch (e) {
      if (mounted) setState(() => _error = e is String ? e : l.shareLocationFailed);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  ChatShare? _build() {
    switch (widget.kind) {
      case AttachChoice.location:
        return _pos == null ? null : ChatShare.location(lat: _pos!.latitude, lng: _pos!.longitude, label: _a.text);
      case AttachChoice.contact:
        final phone = _b.text.replaceAll(RegExp(r'[\s\-().]'), '');
        return _a.text.trim().isEmpty || !RegExp(r'^\+?\d{6,20}$').hasMatch(phone) ? null : ChatShare.contact(name: _a.text, phone: _b.text);
      case AttachChoice.bank:
        final acc = _c.text.replaceAll(RegExp(r'[\s-]'), '');
        final swift = _d.text.replaceAll(' ', '');
        final ok = _a.text.trim().length >= 2 && _b.text.trim().length >= 2 && RegExp(r'^[A-Za-z0-9]{4,34}$').hasMatch(acc) && (swift.isEmpty || RegExp(r'^[A-Za-z0-9]{8}([A-Za-z0-9]{3})?$').hasMatch(swift));
        return ok ? ChatShare.bank(holder: _a.text, bank: _b.text, account: _c.text, swift: _d.text) : null;
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final (IconData icon, String title, String note) = switch (widget.kind) {
      AttachChoice.location => (Icons.location_on_outlined, l.shareLocation, l.shareNoteLocation),
      AttachChoice.contact => (Icons.person_outline_rounded, l.shareContact, l.shareNoteContact),
      _ => (Icons.account_balance_outlined, l.shareBank, l.shareNoteBank),
    };
    final share = _build();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: OlfaColors.primary, borderRadius: OlfaRadius.all(12)),
            child: Icon(icon, color: OlfaColors.white, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: t.h2)),
        ]),
        const SizedBox(height: 18),
        ...switch (widget.kind) {
          AttachChoice.location => [
              OutlinedButton.icon(
                onPressed: _locating ? null : _locate,
                icon: _locating
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: OlfaColors.black))
                    : Icon(_pos == null ? Icons.my_location_rounded : Icons.check_circle_rounded),
                label: Text(_pos == null ? l.shareUseCurrent : l.shareLocationReady),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), foregroundColor: OlfaColors.black),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: t.caption.copyWith(color: OlfaColors.black))),
              const SizedBox(height: 12),
              OlfaTextField(label: l.shareLocationLabel, hint: l.shareLocationLabelHint, controller: _a, maxLength: 120, onChanged: (_) => setState(() {})),
            ],
          AttachChoice.contact => [
              OlfaTextField(label: l.shareContactName, controller: _a, maxLength: 80, autofillHints: const [AutofillHints.name], onChanged: (_) => setState(() {})),
              OlfaTextField(label: l.shareContactPhone, hint: '+971 50 123 4567', controller: _b, keyboardType: TextInputType.phone, autofillHints: const [AutofillHints.telephoneNumber], onChanged: (_) => setState(() {})),
            ],
          _ => [
              OlfaTextField(label: l.shareBankHolder, controller: _a, maxLength: 80, onChanged: (_) => setState(() {})),
              OlfaTextField(label: l.shareBankName, controller: _b, maxLength: 80, onChanged: (_) => setState(() {})),
              OlfaTextField(label: l.shareBankAccount, hint: 'AE07 0331 2345 6789 0123 456', controller: _c, maxLength: 42, onChanged: (_) => setState(() {})),
              OlfaTextField(label: l.shareBankSwift, controller: _d, maxLength: 11, onChanged: (_) => setState(() {})),
            ],
        },
        const SizedBox(height: 4),
        ShareNote(text: note),
        const SizedBox(height: 16),
        PrimaryButton(label: l.send, icon: Icons.send_rounded, onPressed: share == null ? null : () => Navigator.pop(context, share)),
      ]),
    );
  }
}

/// The small note under every shared item (and in its form): advice and the
/// limit of Meetedia's responsibility, as in the Terms of Use.
class ShareNote extends StatelessWidget {
  const ShareNote({super.key, required this.text, this.alignEnd = false});
  final String text;
  final bool alignEnd;
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.info_outline_rounded, size: 12, color: OlfaColors.textMuted)),
          const SizedBox(width: 5),
          Flexible(child: Text(text, textAlign: alignEnd ? TextAlign.end : TextAlign.start, style: context.type.caption.copyWith(fontSize: 11, height: 1.4, color: OlfaColors.textMuted))),
        ],
      );
}

String shareNoteFor(AppLocalizations l, MessageKind k) => switch (k) {
      MessageKind.location => l.shareNoteLocation,
      MessageKind.contact => l.shareNoteContact,
      _ => l.shareNoteBank,
    };

String shareShortLabel(AppLocalizations l, MessageKind k) => switch (k) {
      MessageKind.location => l.shareLocation,
      MessageKind.contact => l.shareContact,
      _ => l.shareBank,
    };

IconData shareIcon(MessageKind k) => switch (k) {
      MessageKind.location => Icons.location_on_outlined,
      MessageKind.contact => Icons.person_outline_rounded,
      _ => Icons.account_balance_outlined,
    };

/// The card inside a bubble for a shared item.
class ShareCard extends StatelessWidget {
  const ShareCard({super.key, required this.share, required this.mine});
  final ChatShare share;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final fg = mine ? OlfaColors.white : OlfaColors.black;
    final muted = fg.withValues(alpha: 0.7);
    Widget line(String label, String value, {bool ltr = false}) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.caption.copyWith(color: muted, fontSize: 11)),
            Text(ltr ? isolateNumbers(value) : value, textDirection: ltr ? TextDirection.ltr : null, style: t.bodyMedium.copyWith(color: fg, fontWeight: FontWeight.w600, fontFamily: ltr ? 'Montserrat' : null)),
          ]),
        );
    Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: TextButton.icon(
            onPressed: onTap,
            icon: Icon(icon, size: 17),
            label: Text(label, overflow: TextOverflow.ellipsis),
            style: TextButton.styleFrom(
              foregroundColor: fg,
              backgroundColor: mine ? OlfaColors.white.withValues(alpha: 0.14) : OlfaColors.gray,
              shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(12)),
              padding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        );
    void copy() {
      Clipboard.setData(ClipboardData(text: share.plainText));
      showToast(context, l.copied);
    }

    final head = Row(children: [
      Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: mine ? OlfaColors.white.withValues(alpha: 0.16) : OlfaColors.gray, borderRadius: OlfaRadius.all(10)),
        child: Icon(shareIcon(share.kind), size: 20, color: fg),
      ),
      const SizedBox(width: 10),
      Flexible(child: Text(shareShortLabel(l, share.kind), style: t.bodyMedium.copyWith(color: fg, fontWeight: FontWeight.w700))),
    ]);
    final body = switch (share.kind) {
      MessageKind.location => [
          if (share.str('label').isNotEmpty) line(l.shareLocationLabel, share.str('label')),
          line(l.shareCoordinates, '${share.str('lat')}, ${share.str('lng')}', ltr: true),
        ],
      MessageKind.contact => [line(l.shareContactName, share.str('name')), line(l.shareContactPhone, share.str('phone'), ltr: true)],
      _ => [
          line(l.shareBankHolder, share.str('holder')),
          line(l.shareBankName, share.str('bank')),
          line(l.shareBankAccount, share.str('account'), ltr: true),
          if (share.str('swift').isNotEmpty) line(l.shareBankSwift, share.str('swift'), ltr: true),
        ],
    };
    final actions = switch (share.kind) {
      MessageKind.location => [
          action(Icons.map_outlined, l.shareOpenMaps, () => launchUrl(Uri.parse('https://maps.google.com/?q=${share.str('lat')},${share.str('lng')}'), mode: LaunchMode.externalApplication)),
          const SizedBox(width: 6),
          action(Icons.copy_rounded, l.copy, copy),
        ],
      MessageKind.contact => [
          action(Icons.call_outlined, l.shareCall, () => launchUrl(Uri(scheme: 'tel', path: share.str('phone')))),
          const SizedBox(width: 6),
          action(Icons.copy_rounded, l.copy, copy),
        ],
      _ => [action(Icons.copy_rounded, l.copy, copy)],
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 280),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        head,
        ...body,
        const SizedBox(height: 10),
        Row(children: actions),
      ]),
    );
  }
}

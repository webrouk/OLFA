import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/localization/bidi_text.dart';
import '../../core/localization/generated/app_localizations.dart';
import '../../core/theme/olfa_colors.dart';
import '../../core/theme/olfa_spacing.dart';
import '../../core/theme/olfa_typography.dart';
import '../../core/widgets/olfa_widgets.dart';
import '../models/models.dart';
import 'labels.dart';
import '../reference/reference_data.dart';
import 'reference_pickers.dart';
import 'verification_ticks.dart';
import 'country_flag.dart';
import 'profile_video.dart';

/// Discovery card, photo first: the main photo (card-size variant, never the
/// original) fills the whole card; name, age, verification, place and glass
/// capsules for nationality, religion and marital status sit on the photo (the
/// bio is on the full profile) over a dark fade at the bottom, so the photo
/// stays large and the card blends into the page. While it's dragged, a heart
/// (like) or a broken heart (pass) grows in the middle of the photo.
class ProfileCard extends StatefulWidget {
  const ProfileCard({super.key, required this.profile, this.likeOpacity = 0, this.passOpacity = 0, this.onOpen, this.actionsInset = 0, this.active = false});
  final UserProfile profile;

  /// 0…1 while the card is dragged to the like side / the pass side.
  final double likeOpacity;
  final double passOpacity;
  final VoidCallback? onOpen;

  /// Room left on the reading-start side for the action buttons that sit on the photo.
  final double actionsInset;

  /// The card on top: a video plays (muted, looping). Cards underneath show its poster.
  final bool active;

  @override
  State<ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<ProfileCard> {
  int _photo = 0;

  @override
  void didUpdateWidget(ProfileCard old) {
    super.didUpdateWidget(old);
    if (old.profile.id != widget.profile.id) _photo = 0;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = context.type;
    final p = widget.profile;
    final photos = p.photos;
    const onPhoto = OlfaColors.white;
    final soft = OlfaColors.white.withValues(alpha: 0.86);
    final like = widget.likeOpacity.clamp(0.0, 1.0).toDouble();
    final pass = widget.passOpacity.clamp(0.0, 1.0).toDouble();

    return Semantics(
      container: true,
      label: nameAge(context, p.name, p.age),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: OlfaColors.black,
          borderRadius: OlfaRadius.all(OlfaRadius.profileCard),
          boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.10), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: GestureDetector(
          // Tapping anywhere on the card opens the full profile.
          behavior: HitTestBehavior.opaque,
          onTap: widget.onOpen,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (p.underReview)
                const _UnderReviewCover()
              else if (photos.isNotEmpty && photos[_photo].isVideo)
                ProfileVideo(url: photos[_photo].videoSdUrl!, posterUrl: photos[_photo].cardUrl, active: widget.active)
              else
                OlfaImage(url: photos.isEmpty ? null : photos[_photo].cardUrl),
              // Dark fade at the bottom: the details read on any photo (white on ≥ 60 % black).
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 300,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0x8C000000), Color(0xE6000000)],
                        stops: [0, 0.45, 1],
                      ),
                    ),
                  ),
                ),
              ),
              // A light wash in the direction of the drag.
              if (like > 0 || pass > 0)
                IgnorePointer(child: ColoredBox(color: like > 0 ? OlfaColors.primary.withValues(alpha: 0.18 * like) : OlfaColors.black.withValues(alpha: 0.28 * pass))),
              if (photos.length > 1)
                PositionedDirectional(
                  top: 10,
                  start: 12,
                  end: 12,
                  child: Row(
                    children: [
                      for (var i = 0; i < photos.length; i++)
                        Expanded(
                          child: Container(
                            height: 3,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: BoxDecoration(color: OlfaColors.white.withValues(alpha: i == _photo ? 1 : 0.55), borderRadius: OlfaRadius.all(2)),
                          ),
                        ),
                    ],
                  ),
                ),
              PositionedDirectional(
                top: 22,
                start: 14,
                child: OlfaTag(l.compatibility(p.compatibility), style: OlfaTagStyle.onImage, icon: Icons.people_alt_outlined),
              ),
              if (p.underReview)
                PositionedDirectional(top: 22, end: 14, child: OlfaTag(l.newUnderReview, style: OlfaTagStyle.onImage, icon: Icons.hourglass_top_rounded))
              else if (activityLevel(online: p.online, activity: p.activity) != null)
                // how recently they were active — coarse, and only when both share it
                PositionedDirectional(top: 22, end: 14, child: _ActivityTag(online: p.online, a: p.activity)),
              // a video: its length, under the activity tag (it plays by itself, muted)
              if (!p.underReview && photos.isNotEmpty && photos[_photo].isVideo)
                PositionedDirectional(
                  top: 58,
                  end: 14,
                  child: ExcludeSemantics(child: OlfaTag(_clip(photos[_photo].durationMs), style: OlfaTagStyle.onImage, icon: Icons.videocam_outlined)),
                ),
              // Heart / broken heart while dragging (decoration: the buttons say the same).
              Center(child: ExcludeSemantics(child: _SwipeMark(like: like, pass: pass))),
              PositionedDirectional(
                start: 18 + widget.actionsInset,
                end: 18,
                bottom: 18,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '${p.name}  ${p.age}',
                            style: t.h1.copyWith(color: onPhoto, fontSize: 28, height: 1.15),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        // a thin light ring keeps the mark clear on the dark fade
                        if (p.verificationLevel != VerificationLevel.none)
                          DecoratedBox(
                            decoration: const BoxDecoration(color: OlfaColors.white, shape: BoxShape.circle),
                            child: Padding(padding: const EdgeInsets.all(1.5), child: VerificationMark(profile: p, size: 20)),
                          ),
                      ],
                    ),
                    if (p.showLocation) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(Icons.place_outlined, size: 15, color: soft),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              '${placeLabel(context, p)} · ${occupationLabel(context, p.occupation)}${p.distanceKm != null ? ' · ${p.distanceKm} km' : ''}',
                              style: t.bodySmall.copyWith(color: soft),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            // nationality · religion · marital status, as glass capsules (like the bottom bar)
                            children: [
                              if (nationalityByIso(p.nationality) case final n?)
                                GlassTag(n.label(langOf(context), female: p.gender == Gender.female), flag: countryOrNull(n.iso)?.flag),
                              if (p.religion != null && religionLabel(context, p.religion).isNotEmpty) GlassTag(religionLabel(context, p.religion)),
                              GlassTag(l.maritalLabel(p.maritalStatus)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(l.profileCompleteShort(p.completeness), style: t.caption.copyWith(color: soft)),
                      ],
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

/// The first part of a profile — the same as on the Explore card: the photo
/// fades to dark at the bottom (the one allowed scrim), with name and age, the
/// verification mark, city · occupation, and nationality / religion / marital
/// status as glass capsules. Used on the full profile so both read alike.
class ProfileIdentityOverlay extends StatelessWidget {
  const ProfileIdentityOverlay({super.key, required this.profile, this.bottomInset = 18});
  final UserProfile profile;

  /// Room left under the text (photo dots / counter sit below it).
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final t = context.type;
    final l = AppLocalizations.of(context);
    final soft = OlfaColors.white.withValues(alpha: 0.86);
    return Stack(fit: StackFit.expand, children: [
      const Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: 260,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x8C000000), Color(0xE6000000)],
                stops: [0, 0.45, 1],
              ),
            ),
          ),
        ),
      ),
      PositionedDirectional(
        start: 18,
        end: 18,
        bottom: bottomInset,
        child: IgnorePointer(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Flexible(child: Text('${p.name}  ${p.age}', style: t.h1.copyWith(color: OlfaColors.white, fontSize: 28, height: 1.15), maxLines: 2)),
              const SizedBox(width: 8),
              if (p.verificationLevel != VerificationLevel.none)
                DecoratedBox(
                  decoration: const BoxDecoration(color: OlfaColors.white, shape: BoxShape.circle),
                  child: Padding(padding: const EdgeInsets.all(1.5), child: VerificationMark(profile: p, size: 20)),
                ),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              Icon(Icons.work_outline_rounded, size: 15, color: soft),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  [if (p.showLocation && placeLabel(context, p).isNotEmpty) placeLabel(context, p), occupationLabel(context, p.occupation)].join(' · '),
                  style: t.bodySmall.copyWith(color: soft),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (nationalityByIso(p.nationality) case final n?) GlassTag(n.label(langOf(context), female: p.gender == Gender.female), flag: countryOrNull(n.iso)?.flag),
              if (p.religion != null && religionLabel(context, p.religion).isNotEmpty) GlassTag(religionLabel(context, p.religion)),
              GlassTag(l.maritalLabel(p.maritalStatus)),
            ]),
          ]),
        ),
      ),
    ]);
  }
}

/// The heart (like) or broken heart (pass) that grows with the drag: white disc,
/// black heart / black broken heart, scaling from 60 % to full size.
class _SwipeMark extends StatelessWidget {
  const _SwipeMark({required this.like, required this.pass});
  final double like;
  final double pass;

  @override
  Widget build(BuildContext context) {
    final v = like > 0 ? like : pass;
    if (v <= 0) return const SizedBox.shrink();
    final isLike = like > 0;
    return Opacity(
      opacity: v,
      child: Transform.scale(
        scale: 0.6 + 0.4 * Curves.easeOutBack.transform(v),
        child: Container(
          width: 112,
          height: 112,
          decoration: BoxDecoration(
            color: OlfaColors.white,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: OlfaColors.black.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 8))],
          ),
          child: Icon(isLike ? Icons.favorite_rounded : Icons.heart_broken_rounded, size: 60, color: isLike ? OlfaColors.primary : OlfaColors.black),
        ),
      ),
    );
  }
}

class _UnderReviewCover extends StatelessWidget {
  const _UnderReviewCover();
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ColoredBox(
      color: OlfaColors.gray,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.hourglass_top_rounded, size: 46, color: OlfaColors.primary),
          const SizedBox(height: 10),
          Text(l.newUnderReview, style: context.type.h3),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 6), child: Text(l.newUnderReviewBody, textAlign: TextAlign.center, style: context.type.bodySmall)),
        ]),
      ),
    );
  }
}

/// A capsule of frosted glass, the same treatment as the floating bottom bar:
/// blurred photo behind, black at 70 %, a faint white rim, white text.
class GlassTag extends StatelessWidget {
  const GlassTag(this.label, {this.flag});
  final String label;

  /// Country flag (emoji) shown before the text, e.g. for the nationality.
  final String? flag;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(999);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: OlfaColors.black.withValues(alpha: 0.70),
            borderRadius: r,
            border: Border.all(color: OlfaColors.white.withValues(alpha: 0.18)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (flag != null) ...[
                // the flag is decoration: the nationality text says it
                CountryFlag.fromEmoji(flag!, width: 18),
                const SizedBox(width: 6),
              ],
              Text(label, style: context.type.caption.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Active today / a day ago / this week / this month / this year" as a glass
/// capsule on the photo; the dot is black for today, white otherwise.
/// 0:12 — a profile video's length (never more than 0:15).
String _clip(int? ms) => '0:${((ms ?? 15000) / 1000).round().clamp(1, 15).toString().padLeft(2, '0')}';

class _ActivityTag extends StatelessWidget {
  const _ActivityTag({required this.online, required this.a});
  final bool online;
  final ActivityBucket? a;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final label = activityLabel(l, online: online, activity: a);
    final r = BorderRadius.circular(999);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(color: OlfaColors.black.withValues(alpha: 0.55), borderRadius: r, border: Border.all(color: OlfaColors.white.withValues(alpha: 0.18))),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                ActivityDot(level: activityLevel(online: online, activity: a)!, size: 9, border: 1.4),
                const SizedBox(width: 6),
                Text(label, style: context.type.caption.copyWith(color: OlfaColors.white, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}


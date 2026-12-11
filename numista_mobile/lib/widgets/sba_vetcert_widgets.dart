import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/sba_vetcert_config.dart';
import '../config/sba_vetcert_copy.dart';
import '../screens/privacy_screen.dart';
import '../screens/public_info_screens.dart';
import '../screens/terms_screen.dart';

/// Unlinked, unaltered official SBA icon rendered exclusively on web when active.
class SbaVetCertIcon extends StatelessWidget {
  final bool isSdvosb;
  final double width;
  final double height;
  final SbaVetCertState? stateOverride;
  final bool? isWebOverride;

  const SbaVetCertIcon({
    super.key,
    this.isSdvosb = false,
    required this.width,
    required this.height,
    this.stateOverride,
    this.isWebOverride,
  });

  @override
  Widget build(BuildContext context) {
    final config = SbaVetCertConfig.instance;
    final activeState = stateOverride ?? config.currentState;
    final effectiveWeb = isWebOverride ?? config.effectiveIsWeb;

    if (!effectiveWeb || !activeState.isActive) {
      return const SizedBox.shrink();
    }

    final path = isSdvosb
        ? SbaVetCertCopy.sdvosbWebIconPath
        : SbaVetCertCopy.vosbWebIconPath;
    final altText = isSdvosb
        ? SbaVetCertCopy.w6SdvosbAlt
        : SbaVetCertCopy.w7VosbAlt;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Semantics(
        label: altText,
        image: true,
        child: ExcludeSemantics(
          child: Image.network(
            path,
            width: width,
            height: height,
            fit: BoxFit.contain,
            semanticLabel: altText,
            errorBuilder: (context, error, stackTrace) {
              return SizedBox(
                width: width,
                height: height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    border: Border.all(color: const Color(0xFF1E3A8A)),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.verified_user_outlined,
                      size: 32,
                      color: Color(0xFF1E3A8A),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// First-page veteran trust block (Option A — 2nd in reading order).
///
/// When active on web: renders unlinked VOSB icon + W1 + W2-VO + W5 next to icon
/// + gated W3 direct SBA profile link + About link.
/// When OFF / lapsed / past sunset / non-web: renders ONLY factual founder line
/// W1 + About link, with zero SBA icons and zero SBA certification copy.
class SbaVetCertTrustBlock extends StatelessWidget {
  final VoidCallback onAboutTap;
  final SbaVetCertState? stateOverride;
  final bool? isWebOverride;

  const SbaVetCertTrustBlock({
    super.key,
    required this.onAboutTap,
    this.stateOverride,
    this.isWebOverride,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SbaVetCertState>(
      valueListenable: SbaVetCertConfig.instance.notifier,
      builder: (context, liveState, _) {
        final state = stateOverride ?? liveState;
        final isWeb = isWebOverride ?? SbaVetCertConfig.instance.effectiveIsWeb;
        final isActive = isWeb && state.isActive;

        if (!isActive) {
          // S3-A (default): compact bordered W1 + About box with zero SBA icons/copy.
          return Container(
            key: const Key('sba_vetcert_flag_off_w1_box'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFCBD5E1)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                const Text(
                  SbaVetCertCopy.w1,
                  style: TextStyle(
                    color: Color(0xFF0F172A),
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                _AccessibleTextLink(
                  label: 'About',
                  onTap: onAboutTap,
                ),
              ],
            ),
          );
        }

        final screenWidth = MediaQuery.sizeOf(context).width;
        final isPhone = screenWidth < 600;
        final double iconWidth = screenWidth >= 1280 ? 96 : (isPhone ? 64 : 80);
        final double iconHeight = screenWidth >= 1280 ? 120 : (isPhone ? 80 : 100);
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);

        return Container(
          key: const Key('sba_vetcert_trust_block'),
          width: double.infinity,
          padding: isPhone ? const EdgeInsets.all(10) : const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFF1E3A8A), width: 1.5),
            borderRadius: BorderRadius.zero,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stackVertical = constraints.maxWidth < 290 || textScale > 1.35;
              final iconWidget = SbaVetCertIcon(
                isSdvosb: false,
                width: iconWidth,
                height: iconHeight,
                stateOverride: state,
                isWebOverride: isWeb,
              );
              final linksWidget = Wrap(
                spacing: isPhone ? 8 : 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (state.showVerifyLink)
                    _VerifyOnSbaLink(url: state.listingUrl),
                  _AccessibleTextLink(
                    label: 'About',
                    onTap: onAboutTap,
                  ),
                ],
              );

              if (!stackVertical && isPhone) {
                // Compact phone two-band layout inside the same white SBA card:
                // Band 1: Unlinked 64x80 icon (16px clear space) beside W1 + W2-VO.
                // Band 2: Full-width W5 directly below + Verify & About links.
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        iconWidget,
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                SbaVetCertCopy.w1,
                                style: TextStyle(
                                  color: Color(0xFF0F172A),
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                SbaVetCertCopy.w2Vo,
                                style: TextStyle(
                                  color: Color(0xFF0F172A),
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      SbaVetCertCopy.w5,
                      style: TextStyle(
                        color: Color(0xFF1E293B),
                        fontSize: 18,
                        fontWeight: FontWeight.w400,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 4),
                    linksWidget,
                  ],
                );
              }

              final copyWidget = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    SbaVetCertCopy.w1,
                    style: TextStyle(
                      color: Color(0xFF0F172A),
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    SbaVetCertCopy.w2Vo,
                    style: TextStyle(
                      color: Color(0xFF0F172A),
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    SbaVetCertCopy.w5,
                    style: TextStyle(
                      color: Color(0xFF1E293B),
                      fontSize: 18,
                      fontWeight: FontWeight.w400,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 8),
                  linksWidget,
                ],
              );

              if (stackVertical) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [iconWidget, const SizedBox(height: 8), copyWidget],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  iconWidget,
                  const SizedBox(width: 8),
                  Expanded(child: copyWidget),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// Shared website footer across landing, PublicInfoShell, Terms, and Privacy.
class NumistaPublicFooter extends StatelessWidget {
  final VoidCallback? onAboutTap;
  final SbaVetCertState? stateOverride;
  final bool? isWebOverride;
  final bool compactOnFirstPage;

  const NumistaPublicFooter({
    super.key,
    this.onAboutTap,
    this.stateOverride,
    this.isWebOverride,
    this.compactOnFirstPage = false,
  });

  void _openRoute(BuildContext context, String route) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PublicInfoShell(targetRoute: route)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SbaVetCertState>(
      valueListenable: SbaVetCertConfig.instance.notifier,
      builder: (context, liveState, _) {
        final state = stateOverride ?? liveState;
        final isWeb = isWebOverride ?? SbaVetCertConfig.instance.effectiveIsWeb;
        final isActive = isWeb && state.isActive;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                _AccessibleTextLink(
                  label: 'About',
                  onTap: onAboutTap ?? () => _openRoute(context, '/about'),
                ),
                const Text('•',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 18)),
                _AccessibleTextLink(
                  label: 'Features',
                  onTap: () => _openRoute(context, '/features'),
                ),
                const Text('•',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 18)),
                _AccessibleTextLink(
                  label: 'Pricing',
                  onTap: () => _openRoute(context, '/pricing'),
                ),
                const Text('•',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 18)),
                _AccessibleTextLink(
                  label: 'FAQ',
                  onTap: () => _openRoute(context, '/faq'),
                ),
                const Text('•',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 18)),
                _AccessibleTextLink(
                  label: 'Terms',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const TermsScreen()),
                    );
                  },
                ),
                const Text('•',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 18)),
                _AccessibleTextLink(
                  label: 'Privacy',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PrivacyScreen()),
                    );
                  },
                ),
              ],
            ),
            if (isActive) ...[
              const SizedBox(height: 16),
              Container(
                key: const Key('sba_vetcert_footer_block'),
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: const Color(0xFF1E3A8A)),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                    final vertical = constraints.maxWidth < 360 || textScale > 1.35;
                    final icon = SbaVetCertIcon(
                      isSdvosb: false,
                      width: 80,
                      height: 100,
                      stateOverride: state,
                      isWebOverride: isWeb,
                    );
                    // N3-A (default): First page shows compact icon + W5 only
                    // (avoiding duplicate W2-VO/Verify); other pages show full footer.
                    final textCol = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!compactOnFirstPage) ...[
                          const Text(
                            SbaVetCertCopy.w2Vo,
                            style: TextStyle(
                              color: Color(0xFF0F172A),
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        const Text(
                          SbaVetCertCopy.w5,
                          style: TextStyle(
                            color: Color(0xFF1E293B),
                            fontSize: 18,
                            height: 1.45,
                          ),
                        ),
                        if (!compactOnFirstPage && state.showVerifyLink) ...[
                          const SizedBox(height: 8),
                          _VerifyOnSbaLink(url: state.listingUrl),
                        ],
                      ],
                    );
                    if (vertical) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [icon, const SizedBox(height: 8), textCol],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        icon,
                        const SizedBox(width: 8),
                        Expanded(child: textCol),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// About-page SBA certification section showing BOTH VOSB + SDVOSB icons (160x200).
class SbaVetCertAboutSection extends StatelessWidget {
  final SbaVetCertState? stateOverride;
  final bool? isWebOverride;

  const SbaVetCertAboutSection({
    super.key,
    this.stateOverride,
    this.isWebOverride,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SbaVetCertState>(
      valueListenable: SbaVetCertConfig.instance.notifier,
      builder: (context, liveState, _) {
        final state = stateOverride ?? liveState;
        final isWeb = isWebOverride ?? SbaVetCertConfig.instance.effectiveIsWeb;
        if (!isWeb || !state.isActive) {
          return const SizedBox.shrink();
        }

        return Container(
          key: const Key('sba_vetcert_about_section'),
          width: double.infinity,
          margin: const EdgeInsets.only(top: 24),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFF1E3A8A), width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                SbaVetCertCopy.w2Vo,
                style: TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                SbaVetCertCopy.w4,
                style: TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SbaVetCertIcon(
                    isSdvosb: false,
                    width: 160,
                    height: 200,
                    stateOverride: state,
                    isWebOverride: isWeb,
                  ),
                  SbaVetCertIcon(
                    isSdvosb: true,
                    width: 160,
                    height: 200,
                    stateOverride: state,
                    isWebOverride: isWeb,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                SbaVetCertCopy.w5,
                style: TextStyle(
                  color: Color(0xFF1E293B),
                  fontSize: 18,
                  height: 1.5,
                ),
              ),
              if (state.showVerifyLink) ...[
                const SizedBox(height: 12),
                _VerifyOnSbaLink(url: state.listingUrl),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _VerifyOnSbaLink extends StatelessWidget {
  final String url;
  const _VerifyOnSbaLink({required this.url});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () async {
        final uri = Uri.tryParse(url);
        if (uri != null) {
          await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
            webOnlyWindowName: '_blank',
          );
        }
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  SbaVetCertCopy.w3Label,
                  style: TextStyle(
                    color: Color(0xFF1D4F91),
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
              SizedBox(width: 6),
              Icon(Icons.open_in_new, size: 18, color: Color(0xFF1D4F91)),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccessibleTextLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _AccessibleTextLink({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: Center(
          widthFactor: 1.0,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF1D4F91),
                fontSize: 18,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import '../widgets/auth_gate.dart';

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  static const _bg      = Color(0xFFF0F2F6);
  static const _surface = Colors.white;
  static const _blue    = Color(0xFF1565C0);
  static const _text    = Color(0xFF0F172A);
  static const _sub     = Color(0xFF64748B);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        title: const Text(
          'Privacy Policy',
          style: TextStyle(
            color: _text,
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
        backgroundColor: _surface,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: _text),
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            } else {
              AuthGate.navigateTo(context);
            }
          },
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: const Color(0xFFE2E8F0), height: 1),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFCBD5E1)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(5),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Numista.AI Privacy Policy',
                      style: TextStyle(
                        color: _text,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Last updated: November 24, 2026',
                      style: TextStyle(color: _sub, fontSize: 13),
                    ),
                    Divider(height: 32, color: Color(0xFFE2E8F0)),
                    
                    Text(
                      'Numista.AI ("we", "our", or "us") is committed to protecting your privacy. This Privacy Policy explains how we collect, use, and share information when you use our mobile and web application.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '1. Information We Collect'),
                    _BulletPoint(
                      boldText: 'Desktop Agent Data: ',
                      text: 'The optional local Desktop Agent accesses your microscope camera (processed entirely locally) and secures account pairing using your email address and an optional device name. High-resolution coin images captured are uploaded directly to your private Google Cloud Storage folder.',
                    ),
                    _BulletPoint(
                      boldText: 'Account & Profile: ',
                      text: 'We utilize Firebase Authentication to securely manage your account via email, optional alias, and a 6-digit security PIN.',
                    ),
                    _BulletPoint(
                      boldText: 'Coin Collection Data: ',
                      text: 'We store your cataloged coins, images, grades, costs, and personal notes securely in Firebase Firestore. Optional Reference Library Contribution: If you voluntarily opt-in via our in-app settings, your anonymized coin photos may be contributed to our public global reference library to help the collector community (this is strictly optional and off by default).',
                    ),
                    _BulletPoint(
                      boldText: 'Estate Planning Profiles (Zero-Knowledge): ',
                      text: 'To protect your privacy, we store only your jurisdiction, marital status, and anonymous beneficiary aliases (e.g. "Primary Heir") in our database. Sensitive names and contact details for yourself, your executors, your attorneys, and your heirs are processed strictly in-memory during generation and are never written to our database. Numista.AI does not retain a copy of your completed PDF report on our servers or Google Cloud Storage.',
                    ),
                    _BulletPoint(
                      boldText: 'Advertising click information (optional, temporary): ',
                      text: 'If you arrive from a Numista.Ai advertisement, our own site code may temporarily remember a click identifier and standard campaign tags (such as "utm" values) in your browser so that, if you later choose to allow ad measurement at signup, we can connect that signup to the ad you clicked. This is stored only in your browser, is not sent to Meta unless you create an account and opt in, and is cleared when you finish signup, when you sign out, or when the browser tab is closed (see "Advertising measurement (Meta)" below).',
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '2. Local Loopback Connectivity'),
                    Text(
                      'The Desktop Agent runs a local loopback server on localhost:5000 using local SSL/TLS encryption. This connection stays entirely within your machine\'s memory space (isolated from external internet traffic) and enforces strict CORS policies to restrict requests exclusively to Numista.AI.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '3. How We Use Your Information'),
                    _BulletPoint(
                      boldText: 'Collection Syncing: ',
                      text: 'To upload microscope scans and log coin records to your personal collection database.',
                    ),
                    _BulletPoint(
                      boldText: 'AI Coin Identification: ',
                      text: 'To analyze coin images securely via Google Cloud\'s Gemini enterprise platform to detect coin type, year, mint mark, and varieties.',
                    ),
                    _BulletPoint(
                      boldText: 'Enrichment & Metrics: ',
                      text: 'To enrich collection records with metadata from numismatic databases (such as PCGS) and estimate valuations.',
                    ),
                    _BulletPoint(
                      boldText: 'Estate PDF Reports: ',
                      text: 'To compile your legal instructions and coin inventory into formatted PDFs for your heirs, executors, or attorneys.',
                    ),
                    _BulletPoint(
                      boldText: 'Direct Sharing Facilitation: ',
                      text: 'To generate local email templates and clipboard text packages to easily share your downloaded inventory directly with your legal counsel.',
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '4. Sharing Your Information'),
                    Text(
                      'We do not sell or rent your coin collection, estate information, or account profile to data brokers or other marketers. We do not place a Meta advertising tracker on our regular website pages.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'If you check the optional box when you create an account, we send Meta (Facebook and Instagram) a one-time notice that an account was created, so we can measure whether our ads are working. That notice is described in the "Advertising measurement (Meta)" section below. It does not include your coin collection, photos, or estate information.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'We also share information with trusted service providers who help us operate the platform:',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    _BulletPoint(
                      boldText: 'Cloud Infrastructure Providers: ',
                      text: 'Your account details, coin collection, and estate profiles are stored securely on Google Firebase (Google Cloud Firestore and Google Cloud Storage).',
                    ),
                    _BulletPoint(
                      boldText: 'Global Reference Library Index: ',
                      text: 'If you explicitly opt-in to contribute images, your anonymized coin photos (stripped of all user identifiers, costs, and personal notes) are hosted in our public reference library bucket on Google Cloud Storage to populate the canonical catalog for all users.',
                    ),
                    _BulletPoint(
                      boldText: 'AI and Numismatic Enrichment Partners: ',
                      text: 'Scanned images are transmitted securely via Google Cloud\'s Gemini enterprise platform (your data is never used to train public models) and coin metadata is sent to PCGS APIs as requested.',
                    ),
                    _BulletPoint(
                      boldText: 'Affiliate Integration Partners: ',
                      text: 'When viewing or interacting with your collection wishlist, the Service integrates with the eBay Partner Network (EPN) to surface live product availability cards. Interacting with these features utilizes standard affiliate tracking identifiers to manage campaign routing, strictly isolated from your personal estate data.',
                    ),
                    _BulletPoint(
                      boldText: 'Legal Compliance: ',
                      text: 'We may disclose your information if required to do so by law or in the good faith belief that such action is necessary to comply with a legal obligation, protect our rights, or prevent fraud.',
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '5. Data Security'),
                    Text(
                      'We implement industry-standard security measures including HTTPS/TLS encryption for all data transfers. Database access is isolated per-user via Firebase rules, ensuring only you can read or write to your personal coin collection. Estate reports are rendered via temporary server infrastructure, ensuring that high-value inventory results combined with real personal identities never exist on static disk storage.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '6. Your Choices & Data Deletion'),
                    Text(
                      'You can edit or delete coin records and estate planning profiles in the app at any time. Accounts can be permanently deleted by emailing support@numista.ai, which wipes all collection history, estate profiles, anonymous generation metadata, any yes/no ad measurement note, the internal registration receipt, and images from Firebase. Local Desktop Agent settings can be deleted by removing the AppData configuration directory.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '7. Advertising measurement (Meta)'),
                    Text(
                      'Numista.Ai may run advertisements on Facebook and Instagram. We do not put Meta\'s tracking code on our regular pages (for example the home page, catalog, pricing page, or your vault).',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'If you create a new account and check the optional "Help us measure our ads" box, we send you to a short confirmation page (on go.numista.ai, or on numista.ai/signup-complete.html if that address is used). Only on that page, and only once, we load Meta\'s measurement tool (the Meta Pixel) and send Meta a single "account created" event (CompleteRegistration). We do not send a page-view event, we do not send your email address or name to Meta, and we do not send your coin collection, photos, notes, purchase costs, or any estate-planning information.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'When that one event is sent, Meta may also receive ordinary technical information created by your browser visit to that confirmation page, such as your IP address, browser type, the page address, and advertising cookies Meta sets or reads on that page (including cookies often called _fbc and _fbp). If you arrived from a Meta ad, the click identifier from that ad may be included so Meta can tell that the signup came from the ad. If we use the go.numista.ai confirmation page, cookies may be set for the .numista.ai site family.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'We also ask Meta to treat this event with "Limited Data Use" and to detect the visitor\'s location, which limits how Meta may use the event for people in certain U.S. states. See Meta\'s explanation of Limited Data Use (developers.facebook.com/docs/marketing-api/overview/data-processing-options/).',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'If you do not check the box, or if your browser sends a Global Privacy Control (GPC) privacy signal, you can still create an account normally. We will not load Meta\'s code and we will not send the signup event.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'This is a one-time notice at signup. We will not send repeat "account created" events for the same account. If the event was already sent, we cannot pull it back from Meta. You can limit how Meta uses information it already has in Meta\'s ad preferences (facebook.com/adpreferences) and through the industry tool at aboutads.info/choices. Meta\'s own privacy policy is at facebook.com/privacy/policy.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'For our own records, we may keep a simple yes/no note that a signup came from a Meta ad (not the click identifier itself) for up to 90 days, then delete that note. A separate internal "already registered" record is kept for the life of the account so we never report the same signup twice. If you delete your account, we delete both.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'To ask a question, to ask us to delete the yes/no ad note, or to delete your account, email support@numista.ai.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '8. Your privacy choices and U.S. state rights'),
                    Text(
                      'You do not have to allow ad measurement to use Numista.Ai. The measurement box on Create Account is optional and is off unless you check it.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'If your browser or an extension sends a Global Privacy Control (GPC) signal, we honor it and will not send a signup notice to Meta, even if the box is checked. Learn more at globalprivacycontrol.org.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'Depending on where you live, you may also have rights to know, access, correct, or delete personal information, or to opt out of certain sales, sharing, or targeted advertising. To make a request, email support@numista.ai. We will not require you to create an account just to make a privacy request. If we need to confirm it is you, we will say so.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'We may not be legally required to follow every state privacy law at our current size, but we follow the practices described here for all users.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 20),

                    _SectionHeader(title: '9. Changes to this Policy'),
                    Text(
                      'We may update this Privacy Policy from time to time. We will notify you of any changes by posting the revised version inside the application and on our website.',
                      style: TextStyle(color: _text, fontSize: 14, height: 1.5),
                    ),
                    SizedBox(height: 28),

                    Divider(height: 1, color: Color(0xFFE2E8F0)),
                    SizedBox(height: 20),
                    Text(
                      'Contact Us',
                      style: TextStyle(
                        color: _text,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'If you have any questions about this Privacy Policy, please contact us at support@numista.ai.',
                      style: TextStyle(color: _sub, fontSize: 13, height: 1.4),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: const TextStyle(
          color: PrivacyScreen._blue,
          fontSize: 16,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class _BulletPoint extends StatelessWidget {
  final String boldText;
  final String text;
  const _BulletPoint({required this.boldText, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 12, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 6, right: 8),
            child: Icon(Icons.circle, size: 5, color: PrivacyScreen._sub),
          ),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: const TextStyle(color: PrivacyScreen._text, fontSize: 14, height: 1.4),
                children: [
                  TextSpan(
                    text: boldText,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(text: text),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:stable_device_id/stable_device_id.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:google_fonts/google_fonts.dart';
import 'splash_screen.dart';

part 'chip_content_screen.dart';
part 'notice_banner.dart';
part 'color_rows.dart';
part 'app_design.dart';

// App ke default rang (internet na ho ya admin ne kuch na chuna ho to ye chalte hain).
// Admin ka chuna hua rang AppDesign.brand / AppDesign.bg me aata hai (app_design.dart).
const Color kBrand = Color(0xFFAD1457);
const Color kBg = Color(0xFFF8F9FA);
const Color kGrey = Color(0xFF6B7280);
const Color kThumbBg = Color(0xFFF1F3F5);

/// Card: halki parchhai, 16 round kone. Rang admin ke "Card ka rang" se.
Card appCard({required Widget child, EdgeInsetsGeometry? margin}) => Card(
      color: AppDesign.cardBase,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: Colors.black26,
      margin: margin ?? EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: child,
    );

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Supabase initialize karein (apni credentials yahan dalein)
  await Supabase.initialize(
    url: 'https://ymiakzzapyhybtoumtbx.supabase.co',
    anonKey: 'sb_publishable_9AC4HbjXewYpiJGOGMPz_A_HKdVimOl',
  );
  await AppDesign.load();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Highschool Assam',
      theme: _buildTheme(),
      home: const SplashScreen(next: DeviceCheckScreen()),
    );
  }
}

// 1. Device Verification & Trial Check Screen
class DeviceCheckScreen extends StatefulWidget {
  const DeviceCheckScreen({super.key});

  @override
  State<DeviceCheckScreen> createState() => _DeviceCheckScreenState();
}

class _DeviceCheckScreenState extends State<DeviceCheckScreen>
    with WidgetsBindingObserver {
  static const String _appVersion = '1.0.0';

  bool isLoading = true;
  bool hasError = false;
  bool paying = false;
  String status = 'trial'; // trial | paid | expired | blocked (server batata hai)
  String deviceId = '';
  int? paidDaysLeft;
  int pricePaise = 1000;
  int periodDays = 30;
  late final Razorpay _rz;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _rz = Razorpay();
    _rz.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onPaySuccess);
    _rz.on(Razorpay.EVENT_PAYMENT_ERROR, _onPayError);
    _rz.on(Razorpay.EVENT_EXTERNAL_WALLET, _onWallet);
    verifyDeviceAndTrial();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rz.clear();
    super.dispose();
  }

  // App wapas khulte hi server se status dobara dekho (access khatam hua ho to pay screen aa jaye)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !paying && !isLoading) {
      verifyDeviceAndTrial(silent: true);
    }
  }

  Future<String> _getDeviceId() async {
    final deviceInfo = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      // Har phone ka apna alag Android ID (same model/company ho tab bhi alag).
      try {
        final aid = await StableDeviceId.getId();
        if (aid.isNotEmpty) return aid;
      } catch (_) {}
      // Android ID na mile to purana tareeka (ye har phone ka alag nahi hota)
      final androidInfo = await deviceInfo.androidInfo;
      return androidInfo.id;
    } else if (Platform.isIOS) {
      final iosInfo = await deviceInfo.iosInfo;
      return iosInfo.identifierForVendor ?? 'unknown';
    }
    return 'unknown_device';
  }

  // Widevine ID: app ki signing key badalne par bhi wahi rehta hai, aur zyadatar phones me factory reset par bhi.
  // Isse server naye install ko purane device se jod leta hai. Na mile to null (sirf Android ID chalega).
  Future<String?> _getWidevineId() async {
    if (!Platform.isAndroid) return null;
    try {
      final w =
          await StableDeviceId.getId(androidSource: AndroidIdSource.widevine);
      return w.isEmpty ? null : w;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> _deviceMeta() async {
    try {
      final di = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await di.androidInfo;
        return {
          'model': '${a.manufacturer} ${a.model}',
          'os': 'Android ${a.version.release}',
        };
      } else if (Platform.isIOS) {
        final i = await di.iosInfo;
        return {'model': '${i.utsname.machine}', 'os': 'iOS ${i.systemVersion}'};
      }
    } catch (_) {}
    return {'model': '', 'os': ''};
  }

  // Server hi tay karta hai: trial / paid / expired / blocked (phone ki date par bharosa nahi)
  Future<void> verifyDeviceAndTrial({bool silent = false}) async {
    if (!silent) {
      setState(() {
        isLoading = true;
        hasError = false;
      });
    }
    try {
      deviceId = await _getDeviceId();
      final meta = await _deviceMeta();
      final widevine = await _getWidevineId();
      final res = await Supabase.instance.client.rpc('register_and_check',
          params: {
            'p_device_id': deviceId,
            'p_model': meta['model'],
            'p_os': meta['os'],
            'p_app_version': _appVersion,
            'p_widevine': widevine,
          });
      final m = Map<String, dynamic>.from(res as Map);
      final st = '${m['status']}';
      int? left;
      if (st == 'paid' && m['paid_until'] != null) {
        final until = DateTime.parse('${m['paid_until']}').toLocal();
        final hours = until.difference(DateTime.now()).inHours;
        left = hours <= 0 ? 0 : (hours / 24).ceil();
      }
      if (!mounted) return;
      setState(() {
        status = st;
        paidDaysLeft = left;
        pricePaise = (m['price_paise'] as num?)?.toInt() ?? pricePaise;
        periodDays = (m['period_days'] as num?)?.toInt() ?? periodDays;
        isLoading = false;
        hasError = false;
      });
    } catch (e) {
      debugPrint('Access check error: $e');
      if (!mounted) return;
      if (silent) return; // chup-chaap check fail ho to jo screen hai wahi rehne do
      // Internet ya server na mile to access nahi dete (pehle ye khula tha)
      setState(() {
        isLoading = false;
        hasError = true;
      });
    }
  }

  String _price() {
    final r = pricePaise / 100;
    return r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(2);
  }

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
  }

  // ---- Payment ----
  Future<void> _startPay() async {
    if (paying) return;
    setState(() => paying = true);
    try {
      final res = await Supabase.instance.client.functions
          .invoke('pay', body: {'action': 'create', 'device_id': deviceId});
      final d = Map<String, dynamic>.from(res.data as Map);
      _rz.open({
        'key': d['key_id'],
        'amount': d['amount'],
        'currency': 'INR',
        'order_id': d['order_id'],
        'name': 'Assam Tuition Solution',
        'description': '$periodDays din ka access',
      });
    } catch (e) {
      debugPrint('Order error: $e');
      if (mounted) setState(() => paying = false);
      _snack('Payment shuru nahi hua. Dobara try karein.');
    }
  }

  Future<void> _onPaySuccess(PaymentSuccessResponse r) async {
    try {
      await Supabase.instance.client.functions.invoke('pay', body: {
        'action': 'verify',
        'device_id': deviceId,
        'order_id': r.orderId,
        'payment_id': r.paymentId,
        'signature': r.signature,
      });
    } catch (e) {
      debugPrint('Verify error: $e'); // webhook se bhi access mil jata hai
    }
    // Server ne access diya ya nahi, kuch baar dekhte hain
    for (var i = 0; i < 6; i++) {
      await verifyDeviceAndTrial(silent: true);
      if (!mounted) return;
      if (status == 'paid') break;
      await Future.delayed(const Duration(seconds: 2));
    }
    if (!mounted) return;
    setState(() => paying = false);
    if (status != 'paid') {
      _snack('Payment mil gaya hai. Access thodi der me chalu ho jayega. Na ho to app dobara kholein.');
    }
  }

  void _onPayError(PaymentFailureResponse r) {
    if (mounted) setState(() => paying = false);
    _snack('Payment nahi hua. Dobara try karein.');
  }

  void _onWallet(ExternalWalletResponse r) {}

  Widget _centerPage({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? button,
  }) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 80, color: AppDesign.brand),
              const SizedBox(height: 20),
              Text(
                title,
                style: const TextStyle(
                    color: Color(0xFF1F2937),
                    fontSize: 20,
                    fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                style: const TextStyle(color: kGrey, fontSize: 16),
                textAlign: TextAlign.center,
              ),
              if (button != null) ...[const SizedBox(height: 30), button],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppDesign.brand)),
      );
    }

    if (hasError) {
      return Scaffold(
        body: _Message(
          text: 'Internet ya server ki dikkat hai. Dobara try karein.',
          onRetry: () => verifyDeviceAndTrial(),
        ),
      );
    }

    if (status == 'blocked') {
      return _centerPage(
        icon: Icons.block,
        title: 'Access band hai',
        subtitle: 'Madad ke liye admin se sampark karein.',
      );
    }

    if (status == 'expired') {
      return _centerPage(
        icon: Icons.lock,
        title: 'এপটোত পঢ়িবলৈ মাহিলী ১০ টকা fees দিব লাগে, সম্পূৰ্ণ এমাহৰ বাবে। অনুগ্ৰহ কৰি peyment কৰক আৰু পঢ়ক। ধন্যবাদ',
        subtitle: '₹${_price()} টকাত $periodDays দিনৰ সুবিধা',
        button: ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: AppDesign.brand,
              foregroundColor: Colors.white,
              padding:
                  const EdgeInsets.symmetric(horizontal: 32, vertical: 12)),
          onPressed: paying ? null : _startPay,
          child: paying
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : Text('Pay ₹${_price()}',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
        ),
      );
    }

    // trial ya paid -> Medium Selection Screen (trial wale ko koi free-tier likha nahi dikhta)
    return MediumSelectionScreen(
      deviceId: deviceId,
      paidDaysLeft: status == 'paid' ? paidDaysLeft : null,
    );
  }
}

// ---------------------------------------------------------------------------
// Helpers: Google Drive / Bunny.net links ko app ke kaam layak URL me badalna
// ---------------------------------------------------------------------------

String? _driveId(String url) {
  if (!url.contains('drive.google.com') && !url.contains('docs.google.com')) {
    return null;
  }
  final m = RegExp(r'/d/([a-zA-Z0-9_-]+)').firstMatch(url) ??
      RegExp(r'[?&]id=([a-zA-Z0-9_-]+)').firstMatch(url);
  return m?.group(1);
}

/// Google Drive photo link -> seedha image URL. Normal link ho to waisa hi.
String imageUrl(String? url) {
  if (url == null || url.trim().isEmpty) return '';
  url = url.trim();
  final id = _driveId(url);
  if (id != null) return 'https://lh3.googleusercontent.com/d/$id=w600';
  return url;
}

/// Bunny Stream video. Teeno me se koi bhi format chalega:
///  1) poora embed link:  https://iframe.mediadelivery.net/embed/LIB/VIDEO
///  2) chhota:            LIB/VIDEO
///  3) koi aur video link (YouTube etc.) as it is
String videoUrl(String url) {
  url = url.trim();
  if (!url.startsWith('http')) {
    url = 'https://iframe.mediadelivery.net/embed/$url';
  }
  if (url.contains('mediadelivery.net') && !url.contains('?')) {
    url = '$url?autoplay=true&preload=true';
  }
  return url;
}

/// YouTube link ya 11 akshar ki video ID se ID nikalta hai, nahi mile to null.
String? youtubeId(String url) {
  url = url.trim();
  if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(url)) return url;
  final m = RegExp(
          r'(?:youtu\.be/|youtube\.com/(?:watch\?(?:.*&)?v=|embed/|shorts/|live/))([A-Za-z0-9_-]{11})')
      .firstMatch(url);
  return m?.group(1);
}

/// PDF: Google Drive link ho to /preview, Bunny/koi direct .pdf link ho to Google viewer.
String pdfUrl(String url) {
  url = url.trim();
  final low = url.toLowerCase();
  if (low.endsWith('.txt') || low.endsWith('.json')) return url;
  final id = _driveId(url);
  if (id != null) return 'https://drive.google.com/file/d/$id/preview';
  return 'https://docs.google.com/gview?embedded=true&url=${Uri.encodeComponent(url)}';
}

final _db = Supabase.instance.client;

/// Parent row (medium / class / subject / chapter) me admin ne jo card style chuna.
/// Values: card | photo | list | rows. Khali ho to [def] (purana column
/// subject_style bhi chalta hai).
String _styleOf(DbRow? parent, {required String def}) {
  final v = '${parent?['child_style'] ?? parent?['subject_style'] ?? ''}'
      .trim()
      .toLowerCase();
  return v.isEmpty ? def : v;
}

String _gridStyleOr(DbRow? parent, String def) {
  final st = _styleOf(parent, def: def);
  return _isGridStyle(st) ? st : def;
}

/// Header (section) ka rang: background se alag dikhe. Brand rang saaf dikhta ho
/// to wahi, warna safed ya gehra (jo background par zyada saaf ho).
Color _sectionColor() {
  double contrast(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final hi = l1 > l2 ? l1 : l2;
    final lo = l1 > l2 ? l2 : l1;
    return (hi + 0.05) / (lo + 0.05);
  }

  final bg = AppDesign.bg;
  final br = AppDesign.brand;
  if (contrast(br, bg) >= 3.5) return br;
  const dark = Color(0xFF1F2937);
  return contrast(Colors.white, bg) >= contrast(dark, bg) ? Colors.white : dark;
}

/// Ek header (section) ke cards ek line me kitne hon: us group ke pehle card ka
/// `section_columns` (1-4). Kuch bhara na ho to null (default chalega).
int? _sectionColsOf(List<DbRow> group) {
  for (final r in group) {
    final v = r['section_columns'];
    final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    if (n != null && n >= 1 && n <= 5) return n;
  }
  return null;
}

/// Har card ka apna size (admin se `card_size`): small | wide | big | full
///  small = 1 khana, wide = 2 khane chaudai, big = 2 khane + zyada unchai,
///  full = poori chaudai.
int _spanOf(DbRow r, int cols) {
  switch ('${r['card_size'] ?? ''}'.trim().toLowerCase()) {
    case 'wide':
    case 'big':
      return cols < 2 ? cols : 2;
    case 'full':
      return cols;
    default:
      return 1;
  }
}

double _heightFactor(DbRow r) =>
    '${r['card_size'] ?? ''}'.trim().toLowerCase() == 'big' ? 1.6 : 1.0;

/// Cards ko unke size ke hisaab se bichhata hai (alag-alag size ek saath chalte hain).
Widget _sizedWrap({
  required List<DbRow> items,
  required int start,
  required int cols,
  required double aspect,
  required Widget Function(BuildContext, int, DbRow) build,
  double spacing = 10,
}) {
  return LayoutBuilder(builder: (context, c) {
    final unit = (c.maxWidth - spacing * (cols - 1)) / cols;
    final h = unit / aspect;
    double widthOf(DbRow r) {
      final sp = _spanOf(r, cols);
      return unit * sp + spacing * (sp - 1);
    }

    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      children: [
        for (var k = 0; k < items.length; k++)
          SizedBox(
            width: widthOf(items[k]),
            height: h * _heightFactor(items[k]),
            child: build(context, start + k, items[k]),
          ),
      ],
    );
  });
}

bool _isGridStyle(String s) => s == 'card' || s == 'photo' || s == 'list';

/// Ek line me kitne card (1 se 4). Khali ho to style ke hisaab se default.
int _colsOf(DbRow? parent, String style) {
  final raw = parent?['child_columns'] ?? parent?['subject_columns'];
  final n = raw is num ? raw.toInt() : int.tryParse('$raw');
  if (n == null) return style == 'photo' ? 2 : 3;
  return n < 1 ? 1 : (n > 5 ? 5 : n);
}

/// true: YouTube video seedha watch page se chalta hai (embed error nahi aata).
/// false: YouTube embed player (abhi 152-4 error de raha hai).
const bool kYoutubeWatchPage = true;

// ---------------------------------------------------------------------------
// Generic grid screen: naam + photo wali kisi bhi list ke liye (Class list)
// ---------------------------------------------------------------------------

typedef DbRow = Map<String, dynamic>;

class ItemGridScreen extends StatefulWidget {
  final String title;
  final String? subtitle;
  final Future<List<DbRow>> Function() loader;
  final void Function(BuildContext context, DbRow item) onTap;
  final IconData fallbackIcon;
  final int columns;
  final double aspect;
  final bool listStyle; // true: ek ke neeche ek, number + photo + naam wali list
  final bool showBanner; // true: upar greeting + notice banner
  final DbRow? bannerMedium; // medium chunne ke baad wali screen par medium ki row
  final String? sectionKey; // jis column ke naam se header (section) banenge, jaise 'section'

  const ItemGridScreen({
    super.key,
    required this.title,
    required this.loader,
    required this.onTap,
    this.subtitle,
    this.fallbackIcon = Icons.menu_book,
    this.columns = 2,
    this.aspect = 0.9,
    this.listStyle = false,
    this.showBanner = false,
    this.bannerMedium,
    this.sectionKey,
  });

  @override
  State<ItemGridScreen> createState() => _ItemGridScreenState();
}

class _ItemGridScreenState extends State<ItemGridScreen> {
  late Future<List<DbRow>> _future = widget.loader();

  void _retry() => setState(() => _future = widget.loader());

  Widget _thumb(DbRow item) {
    final img = imageUrl(item['image_url'] as String?);
    final fallback = Container(
      color: kThumbBg,
      child: Center(
          child: Icon(widget.fallbackIcon, size: 40, color: AppDesign.brand)),
    );
    if (img.isEmpty) return fallback;
    return CachedNetworkImage(
      imageUrl: img,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      placeholder: (_, __) => Container(color: kThumbBg),
      errorWidget: (_, __, ___) => fallback,
    );
  }

  // Grid card: upar photo, neeche naam
  // cols: ek line me kitne card. Zyada card ho to likha chhota aur gap kam.
  Widget _gridCard(BuildContext context, DbRow item, {int cols = 2}) {
    final fs = cols <= 2 ? 16.0 : (cols == 3 ? 14.0 : (cols == 4 ? 12.0 : 11.0));
    final pad = cols <= 3 ? 10.0 : 5.0;
    return appCard(
      child: InkWell(
        onTap: () => widget.onTap(context, item),
        child: Column(
          children: [
            Expanded(child: SizedBox(width: double.infinity, child: _thumb(item))),
            Padding(
              padding: EdgeInsets.all(pad),
              child: Text(
                (item['name'] ?? '') as String,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: fs,
                    color: const Color(0xFF1F2937)),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // List row: number + photo + naam
  Widget _listRow(BuildContext context, int i, DbRow item) {
    return appCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => widget.onTap(context, item),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text('${i + 1}',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: AppDesign.brand)),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(width: 56, height: 56, child: _thumb(item)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  (item['name'] ?? '') as String,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: Color(0xFF1F2937)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF1F2937)),
            ],
          ),
        ),
      ),
    );
  }

  // Section ka header: rang ki patti + naam + patli line
  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 4),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 22,
            decoration: BoxDecoration(
              color: _sectionColor(),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: _sectionColor()),
            ),
          ),
        ],
      ),
    );
  }

  // Items ko section ke hisaab se (lagatar same section) groups me todta hai
  List<Widget> _sectionSlivers(BuildContext context, List<DbRow> items) {
    final key = widget.sectionKey!;
    final slivers = <Widget>[];
    // Khali header wale card pichle card ke header ke neeche hi maane jate hain
    final eff = <String>[];
    var cur = '';
    for (final r in items) {
      final v = '${r[key] ?? ''}'.trim();
      if (v.isNotEmpty) cur = v;
      eff.add(cur);
    }
    var i = 0;
    while (i < items.length) {
      final sec = eff[i];
      var j = i;
      while (j < items.length && eff[j] == sec) {
        j++;
      }
      final group = items.sublist(i, j);
      if (sec.isNotEmpty) {
        slivers.add(SliverToBoxAdapter(child: _sectionHeader(sec)));
      }
      final gc = _sectionColsOf(group) ?? widget.columns;
      // Zyada card ek line me ho to card lamba (patla) rakhte hain taaki photo + naam samayein
      final ga = gc == widget.columns
          ? widget.aspect
          : (const {1: 2.4, 2: 1.1, 3: 0.95, 4: 0.8, 5: 0.7}[gc] ?? widget.aspect);
      slivers.add(SliverPadding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
        sliver: SliverToBoxAdapter(
          child: _sizedWrap(
            items: group,
            start: i,
            cols: gc,
            aspect: ga,
            spacing: gc >= 4 ? 8 : 12,
            build: (context, idx, item) => _gridCard(context, item, cols: gc),
          ),
        ),
      ));
      i = j;
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));
    return slivers;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: AppDesign.brand,
        foregroundColor: Colors.white,
        bottom: widget.subtitle == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(30),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(widget.subtitle!,
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12)),
                ),
              ),
      ),
      body: Column(
        children: [
          if (widget.showBanner) NoticeBanner(medium: widget.bannerMedium),
          Expanded(
            child: FutureBuilder<List<DbRow>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return _Message(
                    text: 'Data load nahi hua. Internet check karein.',
                    onRetry: _retry,
                  );
                }
                final items = snap.data ?? [];
                if (items.isEmpty) {
                  return _Message(
                      text: 'Abhi yahan kuch nahi hai.', onRetry: _retry);
                }
                if (widget.listStyle) {
                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                    itemCount: items.length,
                    itemBuilder: (context, i) => _listRow(context, i, items[i]),
                  );
                }
                if (widget.sectionKey != null) {
                  return CustomScrollView(
                    slivers: _sectionSlivers(context, items),
                  );
                }
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                  itemCount: items.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: widget.columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: widget.aspect,
                  ),
                  itemBuilder: (context, i) => _gridCard(context, items[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;
  const _Message({required this.text, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: const TextStyle(color: kGrey, fontSize: 16)),
          const SizedBox(height: 12),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppDesign.brand, foregroundColor: Colors.white),
            onPressed: onRetry,
            child: const Text('Dobara try karein'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Medium -> 3. Class -> 4. Subject -> 5. Chapter -> 6. Content
// ---------------------------------------------------------------------------

class MediumSelectionScreen extends StatelessWidget {
  final String deviceId;
  final int? paidDaysLeft; // sirf paid user ko limit dikhti hai
  const MediumSelectionScreen(
      {super.key, required this.deviceId, this.paidDaysLeft});

  @override
  Widget build(BuildContext context) {
    final shortId = deviceId.length > 6 ? deviceId.substring(0, 6) : deviceId;
    return ColorRowsScreen(
      title: 'Select Medium',
      subtitle: paidDaysLeft == null
          ? 'ID: $shortId...'
          : 'ID: $shortId... | Paid: $paidDaysLeft Days Left',
      fallbackIcon: Icons.school,
      badge: 'symbol',
      showBanner: true,
      bgColor: AppDesign.bg,
      headColor: AppDesign.brand,
      titleLow: AppDesign.titleLow,
      loader: () async => List<DbRow>.from(
          await _db.from('mediums').select().order('sort_order', ascending: true)),
      onTap: (context, medium) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ClassListScreen(medium: medium)),
      ),
    );
  }
}

class ClassListScreen extends StatelessWidget {
  final DbRow medium;
  const ClassListScreen({super.key, required this.medium});

  @override
  Widget build(BuildContext context) {
    Future<List<DbRow>> loader() async => List<DbRow>.from(
        await _db.from('classes').select().order('sort_order', ascending: true));
    void open(BuildContext context, DbRow cls) => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => SubjectListScreen(medium: medium, cls: cls)),
        );

    // Admin ne medium par card style chuna ho to wahi, warna purana grid
    final st = _styleOf(medium, def: '');
    if (_isGridStyle(st)) {
      return SubjectGridScreen(
        title: '${medium['name']} - Classes',
        fallbackIcon: Icons.class_,
        style: st,
        columns: _colsOf(medium, st),
        sectionKey: 'section',
        top: NoticeBanner(medium: medium),
        loader: loader,
        onTap: open,
      );
    }
    return ItemGridScreen(
      title: '${medium['name']} - Classes',
      fallbackIcon: Icons.class_,
      aspect: 1.1,
      showBanner: true,
      bannerMedium: medium,
      sectionKey: 'section',
      loader: () async => List<DbRow>.from(
          await _db.from('classes').select().order('sort_order', ascending: true)),
      onTap: (context, cls) => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => SubjectListScreen(medium: medium, cls: cls)),
      ),
    );
  }
}

class SubjectListScreen extends StatelessWidget {
  final DbRow medium;
  final DbRow cls;
  const SubjectListScreen({super.key, required this.medium, required this.cls});

  @override
  Widget build(BuildContext context) {
    return SubjectGridScreen(
      title: '${cls['name']} - Subjects',
      fallbackIcon: Icons.book,
      // Admin se (classes table): card ka style aur ek line me kitne card
      style: _gridStyleOr(cls, 'card'),
      columns: _colsOf(cls, _gridStyleOr(cls, 'card')),
      sectionKey: 'section',
      loader: () async {
        final subs = List<DbRow>.from(await _db
            .from('subjects')
            .select()
            .eq('medium_id', medium['id'])
            .eq('class_id', cls['id'])
            .order('sort_order', ascending: true));
        // Har subject ke neeche "N Chapters" (ginti na mile to waisa hi chhod do)
        if (subs.isNotEmpty) {
          try {
            final ch = await _db
                .from('chapters')
                .select('subject_id')
                .inFilter('subject_id', subs.map((s) => s['id']).toList())
                .isFilter('parent_id', null);
            final counts = <dynamic, int>{};
            for (final c in ch) {
              counts[c['subject_id']] = (counts[c['subject_id']] ?? 0) + 1;
            }
            for (final s in subs) {
              final n = counts[s['id']] ?? 0;
              if (n > 0) s['subtitle'] = '$n Chapters';
            }
          } catch (_) {}
        }
        return subs;
      },
      onTap: (context, subject) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ChapterListScreen(subject: subject)),
      ),
    );
  }
}

/// Subject: ek line me 3 card, upar icon / photo, neeche naam
class SubjectGridScreen extends StatefulWidget {
  final String title;
  final Future<List<DbRow>> Function() loader;
  final void Function(BuildContext context, DbRow item) onTap;
  final IconData fallbackIcon;
  final String style; // 'card' (chhota icon card) | 'photo' (badi photo) | 'list' (ek ke neeche ek)
  final int columns; // ek line me kitne card (list me hamesha 1)
  final String? sectionKey; // jaise 'section': Compulsory / Extra headers
  final Widget? top; // list ke upar koi widget (jaise notice banner)
  const SubjectGridScreen({
    super.key,
    required this.title,
    required this.loader,
    required this.onTap,
    this.fallbackIcon = Icons.book,
    this.style = 'card',
    this.columns = 3,
    this.sectionKey,
    this.top,
  });

  @override
  State<SubjectGridScreen> createState() => _SubjectGridScreenState();
}

class _SubjectGridScreenState extends State<SubjectGridScreen> {
  late Future<List<DbRow>> _future = widget.loader();

  // (halka rang, gehra rang) har card ka alag
  static const List<List<Color>> _tints = [
    [Color(0xFFF3E8FD), Color(0xFF7E57C2)],
    [Color(0xFFE8F5E9), Color(0xFF2E7D32)],
    [Color(0xFFE3F2FD), Color(0xFF1565C0)],
    [Color(0xFFFFF3E0), Color(0xFFEF6C00)],
    [Color(0xFFFDECEA), Color(0xFFC62828)],
    [Color(0xFFFFF8E1), Color(0xFFF9A825)],
    [Color(0xFFE0F7FA), Color(0xFF00838F)],
  ];

  void _retry() => setState(() => _future = widget.loader());

  Widget _card(BuildContext context, int i, DbRow item) {
    final t = _tints[i % _tints.length];
    final img = imageUrl(item['image_url'] as String?);
    final sub = '${item['subtitle'] ?? ''}'.trim();
    final icon = Icon(widget.fallbackIcon, size: 30, color: t[1]);
    return Card(
      color: AppDesign.cardBase,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: Colors.black26,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: () => widget.onTap(context, item),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                    color: t[0], borderRadius: BorderRadius.circular(20)),
                child: img.isEmpty
                    ? Center(child: icon)
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: CachedNetworkImage(
                          imageUrl: img,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Center(child: icon),
                          errorWidget: (_, __, ___) => Center(child: icon),
                        ),
                      ),
              ),
              const SizedBox(height: 10),
              Text(
                '${item['name'] ?? ''}',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1F2937),
                    height: 1.25),
              ),
              if (sub.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: kGrey)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // Badi photo wala card: upar photo, neeche naam
  Widget _photoCard(BuildContext context, int i, DbRow item) {
    final t = _tints[i % _tints.length];
    final img = imageUrl(item['image_url'] as String?);
    final sub = '${item['subtitle'] ?? ''}'.trim();
    final fallback = Container(
      color: t[0],
      child: Center(child: Icon(widget.fallbackIcon, size: 40, color: t[1])),
    );
    return Card(
      color: AppDesign.cardBase,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: Colors.black26,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: InkWell(
        onTap: () => widget.onTap(context, item),
        child: Column(
          children: [
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: img.isEmpty
                    ? fallback
                    : CachedNetworkImage(
                        imageUrl: img,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => fallback,
                        errorWidget: (_, __, ___) => fallback,
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  Text('${item['name'] ?? ''}',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1F2937))),
                  if (sub.isNotEmpty)
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: kGrey)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // List row: number + icon/photo + naam (+ chapters)
  Widget _listRow(BuildContext context, int i, DbRow item) {
    final t = _tints[i % _tints.length];
    final img = imageUrl(item['image_url'] as String?);
    final sub = '${item['subtitle'] ?? ''}'.trim();
    final icon = Icon(widget.fallbackIcon, size: 26, color: t[1]);
    return Card(
      color: AppDesign.cardBase,
      surfaceTintColor: Colors.transparent,
      elevation: 2,
      shadowColor: Colors.black26,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: InkWell(
        onTap: () => widget.onTap(context, item),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text('${i + 1}',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: AppDesign.brand)),
              ),
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                    color: t[0], borderRadius: BorderRadius.circular(16)),
                child: img.isEmpty
                    ? Center(child: icon)
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: CachedNetworkImage(
                          imageUrl: img,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Center(child: icon),
                          errorWidget: (_, __, ___) => Center(child: icon),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${item['name'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1F2937))),
                    if (sub.isNotEmpty)
                      Text(sub,
                          style:
                              const TextStyle(fontSize: 12, color: kGrey)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF1F2937)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cardFor(BuildContext context, int i, DbRow item) {
    switch (widget.style) {
      case 'photo':
        return _photoCard(context, i, item);
      case 'list':
        return _listRow(context, i, item);
      default:
        return _card(context, i, item);
    }
  }

  bool get _isList => widget.style == 'list';

  int get _cols => _isList ? 1 : widget.columns;

  double _aspectFor(int cols) {
    if (widget.style == 'photo') {
      return const {1: 1.5, 2: 0.9, 3: 0.78, 4: 0.66, 5: 0.56}[cols] ?? 0.9;
    }
    return const {1: 3.2, 2: 1.0, 3: 0.82, 4: 0.68, 5: 0.58}[cols] ?? 0.82;
  }

  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 2),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 22,
            decoration: BoxDecoration(
              color: _sectionColor(),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: _sectionColor())),
          ),
        ],
      ),
    );
  }

  // Subjects ko section (Compulsory / Extra ...) ke groups me todta hai
  List<Widget> _slivers(BuildContext context, List<DbRow> items) {
    final key = widget.sectionKey;
    // Khali header wale card pichle card ke header ke neeche hi maane jate hain
    final eff = <String>[];
    var cur = '';
    for (final r in items) {
      final v = key == null ? '' : '${r[key] ?? ''}'.trim();
      if (v.isNotEmpty) cur = v;
      eff.add(cur);
    }
    String secOf(int k) => eff[k];
    final out = <Widget>[];
    var i = 0;
    while (i < items.length) {
      final sec = secOf(i);
      var j = i;
      while (j < items.length && secOf(j) == sec) {
        j++;
      }
      final start = i;
      final count = j - i;
      // Is header ke cards ek line me kitne (admin ne chuna ho to wahi, warna poori screen ka)
      final groupCols = _sectionColsOf(items.sublist(start, j)) ?? _cols;
      if (sec.isNotEmpty) out.add(SliverToBoxAdapter(child: _sectionHeader(sec)));
      out.add(SliverPadding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
        sliver: _isList
            ? SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, k) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _cardFor(context, start + k, items[start + k]),
                  ),
                  childCount: count,
                ),
              )
            : SliverToBoxAdapter(
                child: _sizedWrap(
                  items: items.sublist(start, start + count),
                  start: start,
                  cols: groupCols,
                  aspect: _aspectFor(groupCols),
                  build: (context, idx, item) => _cardFor(context, idx, item),
                ),
              ),
      ));
      i = j;
    }
    out.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: AppDesign.brand,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          if (widget.top != null) widget.top!,
          Expanded(
            child: FutureBuilder<List<DbRow>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return _Message(
                    text: 'Data load nahi hua. Internet check karein.',
                    onRetry: _retry,
                  );
                }
                final items = snap.data ?? [];
                if (items.isEmpty) {
                  return _Message(
                      text: 'Abhi yahan kuch nahi hai.', onRetry: _retry);
                }
                return CustomScrollView(slivers: _slivers(context, items));
              },
            ),
          ),
        ],
      ),
    );
  }
}

class ChapterListScreen extends StatelessWidget {
  final DbRow subject;
  final DbRow? parent; // sub-chapter list ke liye: upar wala chapter
  const ChapterListScreen({super.key, required this.subject, this.parent});

  @override
  Widget build(BuildContext context) {
    Future<List<DbRow>> loader() async {
      var q = _db.from('chapters').select().eq('subject_id', subject['id']);
      q = parent == null
          ? q.isFilter('parent_id', null)
          : q.eq('parent_id', parent!['id']);
      return List<DbRow>.from(await q.order('sort_order', ascending: true));
    }

    Future<void> open(BuildContext context, DbRow chapter) async {
      // Agar is chapter ke andar chhote chapters hain to wo dikhao, nahi to content
      List kids = [];
      try {
        kids = await _db
            .from('chapters')
            .select('id')
            .eq('parent_id', chapter['id'])
            .limit(1);
      } catch (_) {}
      if (!context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => kids.isNotEmpty
              ? ChapterListScreen(subject: subject, parent: chapter)
              : ChipContentScreen(chapter: chapter, subject: subject),
        ),
      );
    }

    final title = parent == null ? '${subject['name']}' : '${parent!['name']}';
    // Card style admin se: subject (ya sub-chapter ke liye upar wala chapter) par
    final host = parent ?? subject;
    final st = _styleOf(host, def: 'rows');
    if (_isGridStyle(st)) {
      return SubjectGridScreen(
        title: title,
        fallbackIcon: Icons.menu_book,
        style: st,
        columns: _colsOf(host, st),
        sectionKey: 'section',
        loader: loader,
        onTap: open,
      );
    }
    return ColorRowsScreen(
      title: title,
      fallbackIcon: Icons.menu_book,
      numbered: true,
      loader: loader,
      onTap: open,
    );
  }
}

// Content: Videos / MCQ / Book (purani 3-tab screen; ab ChipContentScreen use hoti hai)

class ContentScreen extends StatefulWidget {
  final DbRow chapter;
  const ContentScreen({super.key, required this.chapter});

  @override
  State<ContentScreen> createState() => _ContentScreenState();
}

class _ContentScreenState extends State<ContentScreen> {
  late Future<List<DbRow>> _future = _load();

  Future<List<DbRow>> _load() async => List<DbRow>.from(await _db
      .from('contents')
      .select()
      .eq('chapter_id', widget.chapter['id'])
      .order('sort_order', ascending: true));

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${widget.chapter['name']}'),
          backgroundColor: AppDesign.brand,
          foregroundColor: Colors.white,
          bottom: const TabBar(
            indicatorColor: Colors.white,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            tabs: [
              Tab(icon: Icon(Icons.video_library), text: 'Videos'),
              Tab(icon: Icon(Icons.quiz), text: 'MCQ'),
              Tab(icon: Icon(Icons.menu_book), text: 'Book'),
            ],
          ),
        ),
        body: FutureBuilder<List<DbRow>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return _Message(
                  text: 'Data load nahi hua.',
                  onRetry: () => setState(() => _future = _load()));
            }
            final all = snap.data ?? [];
            List<DbRow> of(String t) => all.where((r) => r['type'] == t).toList();
            return TabBarView(children: [
              _FileList(
                  items: of('video'),
                  icon: Icons.play_circle_fill,
                  empty: 'Videos jald aayenge',
                  isVideo: true,
                  open: (r) => r['url'] as String),
              _FileList(
                  items: of('pdf'),
                  icon: Icons.quiz,
                  empty: 'MCQ jald aayenge',
                  open: (r) => pdfUrl(r['url'] as String)),
              _QaList(items: of('qa')),
            ]);
          },
        ),
      ),
    );
  }
}

class _FileList extends StatelessWidget {
  final List<DbRow> items;
  final IconData icon;
  final String empty;
  final String Function(DbRow) open;
  final bool isVideo;
  const _FileList(
      {required this.items,
      required this.icon,
      required this.empty,
      required this.open,
      this.isVideo = false});

  // Photo: pehle aapka diya image_url, nahi to YouTube ka apna thumbnail, nahi to icon
  Widget _img(DbRow r, double iconSize) {
    var img = imageUrl(r['image_url'] as String?);
    if (img.isEmpty && isVideo) {
      final yt = youtubeId((r['url'] ?? '').toString());
      if (yt != null) img = 'https://img.youtube.com/vi/$yt/hqdefault.jpg';
    }
    final fallback = Container(
      color: kThumbBg,
      child: Center(child: Icon(icon, color: AppDesign.brand, size: iconSize)),
    );
    if (img.isEmpty) return fallback;
    return CachedNetworkImage(
      imageUrl: img,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      placeholder: (_, __) => Container(color: kThumbBg),
      errorWidget: (_, __, ___) => fallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Center(
          child: Text(empty, style: const TextStyle(color: kGrey, fontSize: 18)));
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final r = items[i];
        // Video ke alawa (MCQ / pdf wali list) har link seedha card me load ho
        if (!isVideo) {
          return _AutoCard(
            title: '${r['title'] ?? ''}'.trim(),
            body: '${r['body'] ?? ''}'.trim(),
            url: '${r['url'] ?? ''}'.trim(),
          );
        }
        void openIt() => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => isVideo
                      ? VideoPlayerScreen(url: open(r))
                      : WebViewScreen(title: '${r['title']}', url: open(r))),
            );
        final title = Text(
          '${r['title']}',
          style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1F2937)),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );
        return appCard(
          margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: InkWell(
            onTap: openIt,
            child: isVideo
                // Video: bada card, upar 16:9 photo, neeche title
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _img(r, 56),
                            Center(
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: const BoxDecoration(
                                    color: Colors.black45,
                                    shape: BoxShape.circle),
                                child: const Icon(Icons.play_arrow,
                                    color: Colors.white, size: 34),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                        child: title,
                      ),
                    ],
                  )
                // PDF: chhota photo/icon baayein, title daayein
                : Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                              width: 72, height: 72, child: _img(r, 34)),
                        ),
                        const SizedBox(width: 14),
                        Expanded(child: title),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _QaList extends StatelessWidget {
  final List<DbRow> items;
  const _QaList({required this.items});

  // Ek square card me photo (poori dikhe, kate nahi)
  Widget _pic(String? raw, {double ratio = 1}) {
    final img = imageUrl(raw);
    return appCard(
      child: AspectRatio(
        aspectRatio: ratio,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: img.isEmpty
              ? const Center(
                  child: Icon(Icons.image_outlined, size: 48, color: kThumbBg))
              : CachedNetworkImage(
                  imageUrl: img,
                  fit: BoxFit.contain,
                  placeholder: (_, __) => const Center(
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  errorWidget: (_, __, ___) => const Center(
                      child: Icon(Icons.broken_image_outlined,
                          size: 48, color: kGrey)),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const Center(
          child: Text('Book jald aayegi',
              style: TextStyle(color: kGrey, fontSize: 18)));
    }
    return ListView.builder(
      itemCount: items.length,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      itemBuilder: (context, i) {
        final r = items[i];
        final title = '${r['title'] ?? ''}';
        final body = '${r['body'] ?? ''}';
        final hasPics = (r['image_url'] ?? '').toString().trim().isNotEmpty ||
            (r['image_url2'] ?? '').toString().trim().isNotEmpty;

        // Photo nahi hai: text + koi bhi link (pdf / drive / txt / json / photo) seedha load ho
        if (!hasPics) {
          return _AutoCard(
              title: title, body: body, url: '${r['url'] ?? ''}'.trim());
        }

        final p1 = '${r['image_url'] ?? ''}'.trim();
        final p2 = '${r['image_url2'] ?? ''}'.trim();

        // Dono photo ho to Double card (ek line me 2), ek hi ho to Single card (poori chaudai)
        final Widget pics = (p1.isNotEmpty && p2.isNotEmpty)
            ? Row(
                children: [
                  Expanded(child: _pic(p1)),
                  const SizedBox(width: 14),
                  Expanded(child: _pic(p2)),
                ],
              )
            : _pic(p1.isNotEmpty ? p1 : p2, ratio: 16 / 10);

        return Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Column(
            children: [
              pics,
              if (title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1F2937)),
                  ),
                ),
              if (body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(body,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14, color: kGrey)),
                ),
            ],
          ),
        );
      },
    );
  }
}

// Video aur PDF dono isi me khulte hain

/// Card ke andar hi Drive / pdf / txt / json file live dikhti hai
class _InlineDoc extends StatefulWidget {
  final String title;
  final String url;
  final bool card; // false: sirf viewer (kisi bade card ke andar)
  const _InlineDoc({required this.title, required this.url, this.card = true});

  @override
  State<_InlineDoc> createState() => _InlineDocState();
}

class _InlineDocState extends State<_InlineDoc> {
  late final WebViewController _c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(Colors.white)
    ..loadRequest(Uri.parse(widget.url));

  void _full() => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => WebViewScreen(
                title: widget.title.isEmpty ? 'File' : widget.title,
                url: widget.url)),
      );

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height * 0.68;
    final view = SizedBox(
      height: h,
      child: WebViewWidget(
        controller: _c,
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
        },
      ),
    );
    if (!widget.card) {
      return Stack(
        children: [
          view,
          Positioned(
            top: 4,
            right: 4,
            child: Material(
              color: Colors.white70,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: 'Poori screen',
                icon: Icon(Icons.open_in_full, color: AppDesign.brand, size: 20),
                onPressed: _full,
              ),
            ),
          ),
        ],
      );
    }
    return appCard(
      margin: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                ),
                IconButton(
                  tooltip: 'Poori screen',
                  icon: Icon(Icons.open_in_full, color: AppDesign.brand),
                  onPressed: _full,
                ),
              ],
            ),
          ),
          view,
        ],
      ),
    );
  }
}

/// Ek card: title + text + us text/url ke andar ka har link apne aap load hokar dikhta hai
class _AutoCard extends StatelessWidget {
  final String title;
  final String body;
  final String url;
  const _AutoCard({required this.title, required this.body, required this.url});

  static final _re = RegExp(r'https?://[^\s]+');

  static bool _isImg(String u) {
    final l = u.toLowerCase().split('?').first;
    return l.endsWith('.jpg') ||
        l.endsWith('.jpeg') ||
        l.endsWith('.png') ||
        l.endsWith('.gif') ||
        l.endsWith('.webp') ||
        u.contains('googleusercontent.com');
  }

  static bool _isTxt(String u) =>
      u.toLowerCase().split('?').first.endsWith('.txt');

  Widget _link(String link) {
    // .txt link: question laal, answer neela, poori lambai (andar scroll nahi)
    if (_isTxt(link)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ColoredTxtView(url: link),
      );
    }
    if (_isImg(link)) {
      final img = imageUrl(link);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: CachedNetworkImage(
            imageUrl: img.isEmpty ? link : img,
            width: double.infinity,
            fit: BoxFit.fitWidth,
            placeholder: (_, __) => const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator())),
            errorWidget: (_, __, ___) => const SizedBox(
                height: 80, child: Center(child: Icon(Icons.broken_image))),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: _InlineDoc(title: title, url: pdfUrl(link), card: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    final seen = <String>{};
    var last = 0;
    for (final m in _re.allMatches(body)) {
      final raw = m.group(0)!;
      final link = raw.replaceAll(RegExp(r'[).,;]+$'), '');
      final before = body.substring(last, m.start).trim();
      if (before.isNotEmpty) {
        parts.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(before, style: const TextStyle(height: 1.5)),
        ));
      }
      seen.add(link);
      parts.add(_link(link));
      last = m.start + link.length;
    }
    final tail = body.substring(last).trim();
    if (tail.isNotEmpty) {
      parts.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(tail, style: const TextStyle(height: 1.5)),
      ));
    }
    if (_re.hasMatch(url) && !seen.contains(url)) parts.add(_link(url));

    return appCard(
      margin: const EdgeInsets.symmetric(vertical: 7),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ...parts,
          ],
        ),
      ),
    );
  }
}

class WebViewScreen extends StatefulWidget {
  final String title;
  final String url;
  const WebViewScreen({super.key, required this.title, required this.url});

  @override
  State<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewScreen> {
  late final WebViewController _c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(Colors.black)
    ..loadRequest(Uri.parse(widget.url));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: AppDesign.brand,
        foregroundColor: Colors.white,
      ),
      body: WebViewWidget(controller: _c),
    );
  }
}

// Video: click karte hi full screen (landscape), back dabate hi chapter me wapas

// Video ke neeche / daayen kitni jagah chhodni hai (skip button upar uthane ke liye). Kam-zyada karna ho to yahi number badlo.
const double _kSkipLiftBottom = 6;
const double _kSkipLiftRight = 0;
// YouTube ke watch page ka upar wala patta (Open App / search / 3 dot) chhupane ka JS.
// Patta chhup jaye to uske neeche dabe CC / settings button dikhte hain.
const String _kHideYtTopJs = r'''
(function(){
  var css = 'ytm-mobile-topbar-renderer,.mobile-topbar-header,header.mobile-topbar-header,ytm-open-app-banner{display:none!important;height:0!important;min-height:0!important}'
          + 'ytm-app,ytm-watch,#app{padding-top:0!important;margin-top:0!important}';
  function run(){
    var st = document.getElementById('__noTop');
    if(!st){
      st = document.createElement('style'); st.id = '__noTop';
      (document.head || document.documentElement).appendChild(st);
    }
    st.textContent = css;
    // Naam badal jaye to "Open App" button dhundh kar uska poora patta chhupao
    var bs = document.querySelectorAll('button,a');
    for(var i=0;i<bs.length;i++){
      if((bs[i].textContent||'').trim()==='Open App'){
        var h = bs[i].closest('header,ytm-mobile-topbar-renderer') || bs[i].parentElement;
        if(h) h.style.display='none';
      }
    }
  }
  run();
  setInterval(run, 700);
})();
''';

class VideoPlayerScreen extends StatefulWidget {
  final String url;
  const VideoPlayerScreen({super.key, required this.url});

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final WebViewController _c;
  bool _showSeek = false;
  bool _ytWatchPage = false; // YouTube ka seedha watch page (usme upar patta aata hai)

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (_ytWatchPage) _c.runJavaScript(_kHideYtTopJs);
        },
        onPageFinished: (_) {
          if (_ytWatchPage) _c.runJavaScript(_kHideYtTopJs);
        },
      ));

    if (_c.platform is AndroidWebViewController) {
      (_c.platform as AndroidWebViewController)
          .setMediaPlaybackRequiresUserGesture(false);
    }

    final yt = youtubeId(widget.url);
    _ytWatchPage = yt != null && kYoutubeWatchPage;
    if (yt != null && kYoutubeWatchPage) {
      // YouTube ka embed 152-4 error deta hai, isliye seedha watch page kholte hain.
      _c.loadRequest(Uri.parse('https://m.youtube.com/watch?v=$yt'));
    } else if (yt != null) {
      // rel=0: sirf aapke channel ke suggestions, fs=0: YouTube ka fullscreen button nahi
      final html = '''
<html><body style="margin:0;background:#000">
<iframe style="position:fixed;inset:0;width:100%;height:100%;border:0"
 src="https://www.youtube.com/embed/$yt?autoplay=1&rel=0&playsinline=1&fs=0&modestbranding=1&enablejsapi=1&origin=https://com.highschool.assam"
 allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>
</body></html>''';
      _c.loadHtmlString(html, baseUrl: 'https://com.highschool.assam');
    } else {
      _c.loadRequest(Uri.parse(videoUrl(widget.url)));
    }
  }

  // Video ko aage/piche karna ya roknaa/chalana (page ke video element par)
  void _seek(int sec) => _c.runJavaScript(
      "var v=document.querySelector('video'); if(v){v.currentTime=Math.max(0,v.currentTime+($sec));}");

  void _toggle() => _c.runJavaScript(
      "var v=document.querySelector('video'); if(v){ if(v.paused){v.play();}else{v.pause();} }");

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Neeche aur daayen kuch jagah chhodte hain taaki YouTube ka "Skip" button poora dikhe
          Positioned(
            left: MediaQuery.of(context).viewPadding.left,
            right: MediaQuery.of(context).viewPadding.right + _kSkipLiftRight,
            top: 0,
            bottom: MediaQuery.of(context).viewPadding.bottom + _kSkipLiftBottom,
            child: WebViewWidget(controller: _c),
          ),
          Positioned(
            top: 8,
            left: 8,
            child: SafeArea(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(30),
                  onTap: () => Navigator.pop(context),
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFE91E63), Color(0xFFFF9800)],
                      ),
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: const [
                        BoxShadow(color: Colors.black54, blurRadius: 6),
                      ],
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.arrow_back, color: Colors.white),
                          SizedBox(width: 6),
                          Text('Back',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_showSeek)
            Positioned(
              bottom: 12,
              left: 0,
              right: 0,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final b in [
                      [Icons.replay_10, () => _seek(-10)],
                      [Icons.play_arrow, _toggle],
                      [Icons.forward_10, () => _seek(10)],
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: IconButton(
                          style: IconButton.styleFrom(
                              backgroundColor: Colors.black45),
                          icon: Icon(b[0] as IconData, color: Colors.white70),
                          onPressed: b[1] as VoidCallback,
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
}


// ---------------------------------------------------------------------------
// .txt link: Question = laal (bold), Answer = neela. Poora text apni lambai me.
//
// Txt file me aise likho:
//   Q no-1. বিহুৰ সামাজিক গুৰুত্ব কি?
//   Ans:- বিহু অসমৰ মূল উৎসৱ।
// ya answer alag line me:  উত্তৰঃ ...
// Agle Q tak ki saari lines answer ke rang me aati hain.
// File UTF-8 me save karni hai, warna Assamese/Bengali bigad jati hai.
// ---------------------------------------------------------------------------
class ColoredTxtView extends StatefulWidget {
  final String url;
  final int startPct; // loading % kahan se shuru ho (Drive link me pehle ka hissa jodne ke liye)
  const ColoredTxtView({super.key, required this.url, this.startPct = 0});

  @override
  State<ColoredTxtView> createState() => _ColoredTxtViewState();
}

class _ColoredTxtViewState extends State<ColoredTxtView> {
  static const Color _qColor = Color(0xFFD32F2F); // laal
  static const Color _aColor = Color(0xFF1565C0); // neela

  // Question line ki shuruaat: Q no-1, Q1, Q., Question, প্রশ্ন / প্ৰশ্ন
  static final RegExp _qStart = RegExp(
    r'^\s*(Q\s*\.?\s*no|Q\s*\d|Q[.:)]|Question|প্রশ্ন|প্ৰশ্ন)',
    caseSensitive: false,
  );
  // Line ke beech me "Ans:-" ya "Ans:"
  static final RegExp _ansInline =
      RegExp(r'\bAns\s*[:\-]+', caseSensitive: false);
  // Line ki shuruaat me "উত্তৰঃ" / "উত্তরঃ"
  static final RegExp _ansStart = RegExp(r'^\s*(উত্তৰ|উত্তর)\s*[:ঃ\-]');

  late Future<List<TextSpan>> _future = _load();

  // Loading ka % (1 se 100). File ka size pata ho to asli, warna dheere dheere 95 tak badhta hai.
  final ValueNotifier<int> _pct = ValueNotifier<int>(0);
  Timer? _tick;
  bool _knownLen = false;

  @override
  void dispose() {
    _tick?.cancel();
    _pct.dispose();
    super.dispose();
  }

  Future<List<TextSpan>> _load() async {
    final client = HttpClient();
    _pct.value = widget.startPct;
    _knownLen = false;
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (_knownLen) return;
      final cur = _pct.value;
      if (cur >= 95) return;
      _pct.value = cur + ((95 - cur) / 12).ceil();
    });
    try {
      final req = await client.getUrl(Uri.parse(widget.url));
      final res = await req.close();
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final total = res.contentLength; // -1 agar pata nahi
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (total > 0) {
          _knownLen = true;
          final real = bytes.length * 100 ~/ total;
          final r = real > 99 ? 99 : real;
          final mapped = widget.startPct + ((100 - widget.startPct) * r ~/ 100);
          if (mapped > _pct.value) _pct.value = mapped;
        }
      }
      _pct.value = 100;
      return _build(utf8.decode(bytes, allowMalformed: true));
    } finally {
      _tick?.cancel();
      client.close();
    }
  }

  TextSpan _span(String t, bool answer) => TextSpan(
        text: t,
        style: TextStyle(
          color: answer ? _aColor : _qColor,
          fontWeight: answer ? FontWeight.normal : FontWeight.bold,
        ),
      );

  List<TextSpan> _build(String text) {
    final spans = <TextSpan>[];
    var answerMode = false;
    for (final line in text.split(RegExp(r'\r?\n'))) {
      if (line.trim().isEmpty) {
        spans.add(const TextSpan(text: '\n'));
        continue;
      }
      final isQuestion = _qStart.hasMatch(line);
      final inline = _ansInline.firstMatch(line);
      if (inline != null) {
        final before = line.substring(0, inline.start);
        if (before.trim().isNotEmpty) {
          spans.add(_span(before, isQuestion ? false : answerMode));
        }
        spans.add(_span(line.substring(inline.start), true));
        answerMode = true;
      } else if (_ansStart.hasMatch(line)) {
        answerMode = true;
        spans.add(_span(line, true));
      } else {
        if (isQuestion) answerMode = false;
        spans.add(_span(line, answerMode));
      }
      spans.add(const TextSpan(text: '\n'));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<TextSpan>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return ValueListenableBuilder<int>(
            valueListenable: _pct,
            builder: (_, v, __) => _PercentLoader(percent: v),
          );
        }
        if (snap.hasError) {
          debugPrint('Txt load error: ${snap.error}');
          return Column(
            children: [
              const Text('Text load nahi hua.'),
              TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Dobara try karein'),
              ),
            ],
          );
        }
        return Text.rich(
          TextSpan(
            style: const TextStyle(fontSize: 17, height: 1.6),
            children: snap.data,
          ),
        );
      },
    );
  }
}


// ---------------------------------------------------------------------------
// Loading ka gola jisme 1 se 100 % dikhta hai (user ko pata rahe ki kitna baaki hai)
// ---------------------------------------------------------------------------
class _PercentLoader extends StatelessWidget {
  final int percent;
  const _PercentLoader({required this.percent});

  @override
  Widget build(BuildContext context) {
    final p = percent < 1 ? 1 : (percent > 100 ? 100 : percent);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 84,
              height: 84,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 84,
                    height: 84,
                    child: CircularProgressIndicator(
                      value: p / 100,
                      strokeWidth: 6,
                      color: AppDesign.brand,
                      backgroundColor: Colors.black12,
                    ),
                  ),
                  Text('$p%',
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1F2937))),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text('Load ho raha hai...',
                style: TextStyle(color: kGrey, fontSize: 14)),
          ],
        ),
      ),
    );
  }
}

// Jab asli % pata na ho (jaise file ka type check ho raha ho): 1 se max tak dheere dheere badhta hai
class _SimPercentLoader extends StatefulWidget {
  final int max;
  const _SimPercentLoader({this.max = 14});

  @override
  State<_SimPercentLoader> createState() => _SimPercentLoaderState();
}

class _SimPercentLoaderState extends State<_SimPercentLoader> {
  int _p = 1;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || _p >= widget.max) return;
      setState(() => _p++);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PercentLoader(percent: _p);
}


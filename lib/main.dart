
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:device_info_plus/device_info_plus.dart';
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
    url: 'PASTE_SUPABASE_URL_HERE',
    anonKey: 'PASTE_SUPABASE_ANON_KEY_HERE',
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

class _DeviceCheckScreenState extends State<DeviceCheckScreen> {
  bool isLoading = true;
  bool isAccessAllowed = false;
  String deviceId = '';
  int remainingDays = 30;

  @override
  void initState() {
    super.initState();
    verifyDeviceAndTrial();
  }

  Future<String> _getDeviceId() async {
    final deviceInfo = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final androidInfo = await deviceInfo.androidInfo;
      return androidInfo.id;
    } else if (Platform.isIOS) {
      final iosInfo = await deviceInfo.iosInfo;
      return iosInfo.identifierForVendor ?? 'unknown';
    }
    return 'unknown_device';
  }

  Future<void> verifyDeviceAndTrial() async {
    try {
      deviceId = await _getDeviceId();
      final supabase = Supabase.instance.client;

      // Check if device exists in database
      final response = await supabase
          .from('devices')
          .select()
          .eq('device_id', deviceId)
          .maybeSingle();

      if (response == null) {
        // Naya device hai, register karein
        await supabase.from('devices').insert({
          'device_id': deviceId,
          'bill_paid': false,
        });
        setState(() {
          isAccessAllowed = true;
          remainingDays = 30;
          isLoading = false;
        });
      } else {
        // Purana device hai, din calculate karein
        final createdAt = DateTime.parse(response['created_at']);
        final difference = DateTime.now().difference(createdAt).inDays;
        bool billPaid = response['bill_paid'] ?? false;

        int daysLeft = 30 - difference;

        if (billPaid || daysLeft > 0) {
          setState(() {
            isAccessAllowed = true;
            remainingDays = daysLeft > 0 ? daysLeft : 0;
            isLoading = false;
          });
        } else {
          // Trial khatam aur bill pay nahi hua
          setState(() {
            isAccessAllowed = false;
            isLoading = false;
          });
        }
      }
    } catch (e) {
      // Error handling
      setState(() {
        isLoading = false;
        isAccessAllowed = true; // Offline/Error fallback
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!isAccessAllowed) {
      // Pay Bill Screen
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock, size: 80, color: AppDesign.brand),
                const SizedBox(height: 20),
                const Text(
                  "Your 30-day free trial has expired!",
                  style: TextStyle(
                      color: Color(0xFF1F2937),
                      fontSize: 20,
                      fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                const Text(
                  "Please pay ₹10 to continue accessing your studies.",
                  style: TextStyle(color: kGrey, fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 30),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppDesign.brand,
                      foregroundColor: Colors.white),
                  onPressed: () {
                    // Yahan payment gateway trigger hoga
                  },
                  child: const Text("Pay ₹10 Now",
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Access granted -> Medium Selection Screen
    return MediumSelectionScreen(
        deviceId: deviceId, remainingDays: remainingDays);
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
    if (n != null && n >= 1 && n <= 4) return n;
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
  return n < 1 ? 1 : (n > 4 ? 4 : n);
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
  Widget _gridCard(BuildContext context, DbRow item) {
    return appCard(
      child: InkWell(
        onTap: () => widget.onTap(context, item),
        child: Column(
          children: [
            Expanded(child: SizedBox(width: double.infinity, child: _thumb(item))),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                (item['name'] ?? '') as String,
                style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: Color(0xFF1F2937)),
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
    var i = 0;
    while (i < items.length) {
      final sec = '${items[i][key] ?? ''}'.trim();
      var j = i;
      while (j < items.length && '${items[j][key] ?? ''}'.trim() == sec) {
        j++;
      }
      final group = items.sublist(i, j);
      if (sec.isNotEmpty) {
        slivers.add(SliverToBoxAdapter(child: _sectionHeader(sec)));
      }
      slivers.add(SliverPadding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
        sliver: SliverToBoxAdapter(
          child: _sizedWrap(
            items: group,
            start: i,
            cols: _sectionColsOf(group) ?? widget.columns,
            aspect: widget.aspect,
            spacing: 12,
            build: (context, idx, item) => _gridCard(context, item),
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
              

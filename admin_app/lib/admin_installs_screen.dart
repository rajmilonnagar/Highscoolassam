import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Naye installs (devices), unka trial / paid status, din badhana-ghatana, block,
// aur price / trial din ki settings. Sab kuch sirf admin login se (RLS).

final _isb = Supabase.instance.client;

String _two(int n) => n.toString().padLeft(2, '0');
String _fmt(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';
String _fmtDate(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year}';
DateTime? _dt(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
int _daysLeft(DateTime until) {
  final h = until.difference(DateTime.now()).inHours;
  return h <= 0 ? 0 : (h / 24).ceil();
}

class InstallsScreen extends StatefulWidget {
  const InstallsScreen({super.key});

  @override
  State<InstallsScreen> createState() => _InstallsScreenState();
}

class _InstallsScreenState extends State<InstallsScreen> {
  List<Map<String, dynamic>> _all = [];
  Map<String, dynamic> _settings = {};
  bool _loading = true;
  String _err = '';
  String _filter = 'all';

  int get _trialDays => (_settings['trial_days'] as num?)?.toInt() ?? 3;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      final rows = await _isb
          .from('devices')
          .select()
          .order('created_at', ascending: false)
          .limit(500);
      final s =
          await _isb.from('app_settings').select().eq('id', 1).maybeSingle();
      if (!mounted) return;
      setState(() {
        _all = List<Map<String, dynamic>>.from(rows);
        _settings = s == null ? {} : Map<String, dynamic>.from(s);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = '$e';
        _loading = false;
      });
    }
  }

  // trial | paid | expired | blocked  (server jaisa hi hisaab)
  String _statusOf(Map<String, dynamic> d) {
    final now = DateTime.now();
    if (d['blocked'] == true) return 'blocked';
    final paid = _dt(d['paid_until']);
    if (paid != null && paid.isAfter(now)) return 'paid';
    final trial = _dt(d['trial_until']) ??
        (_dt(d['created_at']) ?? now).add(Duration(days: _trialDays));
    return trial.isAfter(now) ? 'trial' : 'expired';
  }

  Color _statusColor(String s) {
    switch (s) {
      case 'paid':
        return Colors.green;
      case 'trial':
        return Colors.blue;
      case 'blocked':
        return Colors.red;
      default:
        return Colors.orange;
    }
  }

  String _statusLabel(String s) {
    switch (s) {
      case 'paid':
        return 'PAID';
      case 'trial':
        return 'FREE';
      case 'blocked':
        return 'BLOCK';
      default:
        return 'KHATAM';
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final now = DateTime.now();
    final week = now.subtract(const Duration(days: 7));
    return _all.where((d) {
      switch (_filter) {
        case 'new':
          final c = _dt(d['created_at']);
          return c != null && c.isAfter(week);
        case 'trial':
        case 'paid':
        case 'expired':
        case 'blocked':
          return _statusOf(d) == _filter;
        default:
          return true;
      }
    }).toList();
  }

  // ---- din badhana / ghatana ----
  Future<void> _adjust(Map<String, dynamic> d, String col, String name) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$name din'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Badhane ke liye number likho (jaise 7). Ghatane ke liye minus ke saath (jaise -2).'),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(signed: true),
              decoration: const InputDecoration(
                  labelText: 'Din', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    final days = int.tryParse(c.text.trim());
    if (ok != true || days == null || days == 0) return;

    final now = DateTime.now();
    final cur = _dt(d[col]);
    final base = days > 0
        ? ((cur != null && cur.isAfter(now)) ? cur : now)
        : (cur ?? now);
    final next = base.add(Duration(days: days));
    try {
      await _isb
          .from('devices')
          .update({col: next.toUtc().toIso8601String()}).eq(
              'device_id', d['device_id']);
      _snack('$name ab ${_fmtDate(next)} tak');
      _load();
    } catch (e) {
      _snack('Save nahi hua: $e');
    }
  }

  Future<void> _toggleBlock(Map<String, dynamic> d) async {
    final now = d['blocked'] == true;
    try {
      await _isb
          .from('devices')
          .update({'blocked': !now}).eq('device_id', d['device_id']);
      _snack(now ? 'Unblock ho gaya' : 'Block ho gaya');
      _load();
    } catch (e) {
      _snack('Save nahi hua: $e');
    }
  }

  void _openActions(Map<String, dynamic> d) {
    final st = _statusOf(d);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: SelectableText(
                  '${d['device_model'] ?? 'Unknown phone'}\n'
                  'ID: ${d['device_id']}\n'
                  '${d['os_version'] ?? ''}  |  App: ${d['app_version'] ?? '-'}\n'
                  'Install: ${_dt(d['created_at']) == null ? '-' : _fmt(_dt(d['created_at'])!)}\n'
                  'Widevine pehchan: ${(d['widevine_id'] ?? '').toString().isEmpty ? 'nahi (sirf Android ID)' : 'save hai'}\n'
                  'Aakhri baar khula: ${_dt(d['last_seen']) == null ? '-' : _fmt(_dt(d['last_seen'])!)}\n'
                  'Free (trial) tak: ${_dt(d['trial_until']) == null ? '-' : _fmtDate(_dt(d['trial_until'])!)}\n'
                  'Paid tak: ${_dt(d['paid_until']) == null ? '-' : _fmtDate(_dt(d['paid_until'])!)}\n'
                  'Abhi: ${_statusLabel(st)}',
                  style: const TextStyle(height: 1.5),
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.card_giftcard),
                title: const Text('Free din badhao / ghatao'),
                onTap: () {
                  Navigator.pop(ctx);
                  _adjust(d, 'trial_until', 'Free');
                },
              ),
              ListTile(
                leading: const Icon(Icons.currency_rupee),
                title: const Text('Paid din badhao / ghatao'),
                onTap: () {
                  Navigator.pop(ctx);
                  _adjust(d, 'paid_until', 'Paid');
                },
              ),
              ListTile(
                leading: Icon(
                    d['blocked'] == true ? Icons.lock_open : Icons.block,
                    color: Colors.red),
                title: Text(d['blocked'] == true ? 'Unblock karo' : 'Block karo'),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggleBlock(d);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  // ---- price / trial settings ----
  Future<void> _openSettings() async {
    final price = TextEditingController(
        text: (((_settings['price_paise'] as num?) ?? 1000) / 100)
            .toString()
            .replaceAll(RegExp(r'\.0$'), ''));
    final trial = TextEditingController(text: '$_trialDays');
    final period = TextEditingController(
        text: '${(_settings['period_days'] as num?)?.toInt() ?? 30}');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Price aur din'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: price,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Price (₹) ek payment ka',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: period,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Ek payment se kitne din ka access',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: trial,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Naye user ko free din',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              const Text(
                'Naya price agle payment se lagu hoga. Naye free din sirf naye installs ko milenge.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;

    final p = double.tryParse(price.text.trim());
    final pd = int.tryParse(period.text.trim());
    final td = int.tryParse(trial.text.trim());
    if (p == null || p < 1 || pd == null || pd < 1 || td == null || td < 0) {
      _snack('Sahi number likho (price kam se kam ₹1).');
      return;
    }
    try {
      await _isb.from('app_settings').update({
        'price_paise': (p * 100).round(),
        'period_days': pd,
        'trial_days': td,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', 1);
      _snack('Save ho gaya');
      _load();
    } catch (e) {
      _snack('Save nahi hua: $e');
    }
  }

  Widget _stat(String label, int n) => Expanded(
        child: Column(
          children: [
            Text('$n',
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text(label, style: const TextStyle(fontSize: 11)),
          ],
        ),
      );

  Widget _summary() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final week = now.subtract(const Duration(days: 7));
    final month = now.subtract(const Duration(days: 30));
    int count(bool Function(Map<String, dynamic>) f) => _all.where(f).length;
    bool after(Map<String, dynamic> d, DateTime t) {
      final c = _dt(d['created_at']);
      return c != null && c.isAfter(t);
    }

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            _stat('Naye aaj', count((d) => after(d, today))),
            _stat('7 din', count((d) => after(d, week))),
            _stat('30 din', count((d) => after(d, month))),
            _stat('Paid abhi', count((d) => _statusOf(d) == 'paid')),
            _stat('Kul', _all.length),
          ],
        ),
      ),
    );
  }

  Widget _chips() {
    const items = [
      ['all', 'Sab'],
      ['new', 'Naye (7 din)'],
      ['trial', 'Free'],
      ['paid', 'Paid'],
      ['expired', 'Khatam'],
      ['blocked', 'Block'],
    ];
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          for (final it in items)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: ChoiceChip(
                label: Text(it[1]),
                selected: _filter == it[0],
                onSelected: (_) => setState(() => _filter = it[0]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tile(Map<String, dynamic> d) {
    final st = _statusOf(d);
    final model = '${d['device_model'] ?? ''}'.trim();
    final id = '${d['device_id']}';
    final shortId = id.length > 8 ? '${id.substring(0, 8)}...' : id;
    final created = _dt(d['created_at']);
    final trial = _dt(d['trial_until']);
    final paid = _dt(d['paid_until']);

    String detail;
    if (st == 'paid' && paid != null) {
      detail = 'Paid: ${_fmtDate(paid)} tak (${_daysLeft(paid)} din)';
    } else if (st == 'trial' && trial != null) {
      detail = 'Free: ${_daysLeft(trial)} din bache';
    } else if (st == 'blocked') {
      detail = 'Block hai';
    } else {
      detail = 'Access khatam';
    }

    return ListTile(
      isThreeLine: true,
      title: Text(model.isEmpty ? 'Unknown phone' : model,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          '$shortId  |  ${created == null ? '-' : _fmt(created)}\n$detail'),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: _statusColor(st).withAlpha(30),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _statusColor(st)),
        ),
        child: Text(_statusLabel(st),
            style: TextStyle(
                color: _statusColor(st),
                fontWeight: FontWeight.bold,
                fontSize: 12)),
      ),
      onTap: () => _openActions(d),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _filtered;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Naye installs / Users'),
        actions: [
          IconButton(
            tooltip: 'Price aur din',
            icon: const Icon(Icons.currency_rupee),
            onPressed: _loading ? null : _openSettings,
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                            'Load nahi hua (payment_setup.sql chalayi?):\n$_err',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                            onPressed: _load,
                            child: const Text('Dobara try')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      _summary(),
                      _chips(),
                      if (list.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(40),
                          child: Center(child: Text('Koi device nahi')),
                        ),
                      for (final d in list) ...[
                        _tile(d),
                        const Divider(height: 1),
                      ],
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
    );
  }
}

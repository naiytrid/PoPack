import '../i18n.dart';
import 'package:flutter/material.dart';
import '../skeleton.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core.dart';
import '../widgets.dart';
import 'admin_order_detail.dart';
import 'product_form.dart';
import 'add_stock_dialog.dart';
import '../fx.dart';

class AdminPage extends StatefulWidget {
  final String section; // orders | products | users | report
  const AdminPage({super.key, this.section = 'orders'});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _btn = FilledButton.styleFrom(backgroundColor: brand, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)));

  late Future<List> data = _fetch();
  late Future<List> cats = _cats();
  String q = '', flt = 'all'; // kata kunci & filter aktif
  int? cat; // filter kategori (halaman produk)

  @override
  void initState() {
    super.initState();
    sync.addListener(_onSync); // auto reload saat data berubah
  }

  @override
  void dispose() {
    sync.removeListener(_onSync);
    super.dispose();
  }

  void _onSync() {
    if (!mounted) return;
    setState(() {
      data = _fetch();
      cats = _cats();
    });
  }

  Future<List> _cats() async => await sb.from('categories').select().order('id');

  Future<List> _fetch() async {
    switch (widget.section) {
      case 'products':
        return await fetchAdminProducts();
      case 'users':
        return await sb.from('profiles').select().order('created_at', ascending: false);
      case 'report':
        return await sb
          .from('orders')
          .select('created_at,order_items(qty,price,products(name))')
          .inFilter('status', ['processing', 'completed']);
      default:
        return await sb
            .from('orders')
            .select('id,status,created_at,payment_proof_path,payment_status,delivery_method,shipping_fee,profiles(full_name,company),order_items(qty,price,variant_name,products(name))')
            .order('created_at', ascending: false);
    }
  }

  void _reload() => setState(() => data = _fetch());

  Future<void> _run(Future<void> Function() act) async {
    try {
      await act();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Failed: {e}'.trf({'e': e}));
    }
    if (mounted) _reload();
  }

  Widget _wrap(Widget w) => Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: w));

  // ---------- komponen filter & kerangka ----------
  Widget _chip(String label, bool sel, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(label.tr),
          selected: sel,
          showCheckmark: false,
          onSelected: (_) => onTap(),
          backgroundColor: Colors.white,
          selectedColor: brand,
          side: BorderSide(color: sel ? brand : line),
          labelStyle: TextStyle(color: sel ? Colors.white : ink, fontWeight: FontWeight.w600, fontSize: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
      );

  Widget _bar(String hint, List<(String, String)> opts, {Widget? extra}) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: Container(
                decoration: cardDeco(10),
                child: TextField(
                  onChanged: (v) => setState(() => q = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    hintText: hint,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ),
            if (extra != null) ...[const SizedBox(width: 8), extra],
          ]),
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: ListView(scrollDirection: Axis.horizontal, children: [for (final o in opts) _chip(o.$2, flt == o.$1, () => setState(() => flt = o.$1))]),
          ),
        ]),
      );

  Widget _async(Widget Function(List) build) => FutureBuilder<List>(
        future: data,
        builder: (_, s) {
          if (s.hasError) return Center(child: Text('${s.error}'));
          if (!s.hasData) return const CardListSkeleton();
          return RefreshIndicator(
            onRefresh: () async {
              _reload();
              await data;
            },
            child: build(s.data!),
          );
        },
      );

  Widget _section(String hint, List<(String, String)> opts, Widget Function(List) build, {Widget? extra}) =>
      Column(children: [_bar(hint, opts, extra: extra), Expanded(child: _async(build))]);

  Widget _empty(String t) => ListView(children: [Padding(padding: const EdgeInsets.all(40), child: Center(child: Text(t, style: const TextStyle(color: muted))))]);

  Widget _pill(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: c.withAlpha(28), borderRadius: BorderRadius.circular(20)),
        child: Text(t, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w700)),
      );

  // ================= ORDERS =================
  Future<void> _open(Map o) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => AdminOrderDetailPage('${o['id']}')));
    if (mounted) _reload();
  }

  List<Widget> _acts(Map o) {
    Widget b(String t, VoidCallback? onTap, [Color? c]) => TextButton(
          onPressed: onTap,
          child: Text(t, style: TextStyle(color: onTap == null ? null : c, fontWeight: FontWeight.w700)),
        );
    Widget st(String t, String s, [Color? c]) =>
        b(t, () => _run(() async => await sb.rpc('admin_set_order_status', params: {'oid': o['id'], 'new_status': s})), c);

    switch (o['status']) {
      case 'pending':
        return [st('Reject'.tr, 'rejected', Colors.red)];
      case 'approved':
        {
          final proofReady = o['payment_status'] == 'uploaded';
          return [
            if (proofReady) b('Review Proof'.tr, () => _open(o), const Color(0xFFEA580C)),
            b('Cancel'.tr, () async {
              final r = await askReason(context, title: 'Cancel this order?'.tr, hint: 'Reason (the customer will see this)'.tr, confirmText: 'Cancel order'.tr);
              if (r != null) await _run(() async => await sb.rpc('admin_cancel_order', params: {'oid': o['id'], 'reason': r}));
            }, Colors.red),
          ];
        }
      case 'cancel_requested':
        return [st('Reject Cancel'.tr, 'reject_cancel'), st('Approve Cancel'.tr, 'cancelled', Colors.red)];
      default:
        return [];
    }
  }

  Widget? _primary(Map o) {
    final hasProof = o['payment_status'] == 'uploaded';
    FilledButton big(String t, VoidCallback? onTap) => FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A), minimumSize: const Size.fromHeight(44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          onPressed: onTap,
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
        );
    VoidCallback status(String s) => () => _run(() async => await sb.rpc('admin_set_order_status', params: {'oid': o['id'], 'new_status': s}));
    switch (o['status']) {
      case 'pending':
        // Opens the detail page so the admin can set the shipping fee before approving.
        return big(isDelivery(o) ? 'Review & Set Shipping Fee'.tr : 'Review & Approve'.tr, () => _open(o));
      case 'approved':
        return big('Confirm & Process'.tr, hasProof ? status('processing') : null);
      case 'processing':
        return big('Mark as Completed'.tr, status('completed'));
      default:
        return null;
    }
  }

  Widget _orders() => _section(
        'Search name / company'.tr,
        const [
          ('all', 'All'),
          ('pending', 'Awaiting approval'),
          ('approved', 'Awaiting payment proof'),
          ('processing', 'Processing'),
          ('completed', 'Completed'),
          ('cancel_requested', 'Cancel requested'),
          ('cancelled', 'Cancelled'),
          ('rejected', 'Rejected'),
        ],
        (l) {
          final rows = l.where((o) {
            if (flt != 'all' && o['status'] != flt) return false;
            if (q.isEmpty) return true;
            final w = o['profiles'];
            return '${w?['full_name'] ?? ''} ${w?['company'] ?? ''}'.toLowerCase().contains(q);
          }).toList();
          if (rows.isEmpty) return _empty('No orders'.tr);
          return ListView(padding: const EdgeInsets.only(top: 8, bottom: 24), children: [for (final o in rows) OrderCard(o: o, admin: true, actions: _acts(o), primary: _primary(o), onTap: () => _open(o))]);
        },
      );

  // ================= PRODUK =================
  Future<void> _saveImages(String pid, List<String> images) async {
    await sb.from('product_images').delete().eq('product_id', pid);
    if (images.isEmpty) return;
    await sb.from('product_images').insert([
      for (var i = 0; i < images.length; i++) {'product_id': pid, 'url': images[i], 'position': i}
    ]);
  }

  Future<void> _saveVariants(String pid, List<Map<String, dynamic>> vs) async {
    final keep = [for (final v in vs) if (v['id'] != null) '${v['id']}'];
    var del = sb.from('product_variants').delete().eq('product_id', pid);
    if (keep.isNotEmpty) del = del.not('id', 'in', '(${keep.join(',')})');
    await del;
    for (var i = 0; i < vs.length; i++) {
      final v = vs[i];
      final tiers = (v['tiers'] as List).cast<Map<String, dynamic>>();
      final row = {'product_id': pid, 'name': v['name'], 'price': v['price'], 'min_order': v['min_order'], 'position': i};
      String vid;
      if (v['id'] != null) {
        await sb.from('product_variants').update(row).eq('id', v['id']);
        vid = '${v['id']}';
      } else {
        final r = await sb.from('product_variants').insert(row).select('id').single();
        vid = '${r['id']}';
      }
      await sb.from('variant_price_tiers').delete().eq('variant_id', vid);
      await sb.from('variant_price_tiers').insert([for (final t in tiers) {'variant_id': vid, ...t}]);
    }
  }

  Future<void> _form([Product? p]) async {
    final List cl = await sb.from('categories').select().order('id');
    if (!mounted) return;
    final d = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => ProductForm(p: p, cats: cl)),
    );
    if (d == null) return;
    await _run(() async {
      final images = (d.remove('images') as List).cast<String>();
      final variants = (d.remove('variants') as List).cast<Map<String, dynamic>>();
      d['price'] = variants.map((v) => v['price'] as num).reduce((a, b) => a < b ? a : b); // harga "mulai dari"
      d['image_url'] = images.isEmpty ? null : images.first; // sampul
      String pid;
      if (p == null) {
        final r = await sb.from('products').insert(d).select('id').single();
        pid = r['id'];
      } else {
        final r = await sb.from('products').update(d).eq('id', p.id).select();
        if (r.isEmpty) {
          if (mounted) toast(context, 'Could not save (check permissions/RLS in Supabase)'.tr);
          return;
        }
        pid = p.id;
      }
      await _saveImages(pid, images);
      await _saveVariants(pid, variants);
      if (mounted) toast(context, p == null ? 'Product added'.tr : 'Product updated'.tr);
    });
  }

  Future<void> _addStock(Product p) async {
  final n = await showDialog<int>(context: context, builder: (_) => AddStockDialog(p: p));
    if (n == null) return;
    await _run(() async {
      final res = await sb.rpc('admin_add_stock', params: {'pid': p.id, 'amount': n});
      if (mounted) toast(context, '+{n} pcs. Stock of {p} is now {s}'.trf({'n': nf(n), 'p': p.name, 's': nf(res as num)}));
    });
  }

  bool _isLow(Product p) => p.stock != null && p.stock! < p.variants.map((v) => v.minOrder).reduce((a, b) => a < b ? a : b);

  Future<void> _delete(Product p) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text('Delete product?'.tr),
              content: Text('"{p}" will be deleted permanently.'.trf({'p': p.name})),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel'.tr)),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete'.tr, style: TextStyle(color: Colors.red))),
              ],
            ));
    if (ok != true) return;
    await _run(() async {
      try {
        final r = await sb.from('products').delete().eq('id', p.id).select();
        if (mounted) toast(context, r.isEmpty ? 'Could not delete (check permissions/RLS in Supabase)'.tr : 'Product deleted'.tr);
      } on PostgrestException catch (e) {
        if (e.code == '23503') {
          if (mounted) toast(context, 'This product has been ordered before, deactivate it instead'.tr);
        } else {
          rethrow;
        }
      }
    });
  }

  Widget _thumb(Product p) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 56,
          height: 56,
          child: (p.image == null || p.image!.isEmpty)
              ? Container(color: bg, child: const Icon(Icons.inventory_2_outlined, color: muted))
              : Image.network(p.image!, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(color: bg, child: const Icon(Icons.broken_image_outlined, color: muted))),
        ),
      );

  Widget _productRow(Product p) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: line)),
          child: InkWell(
            onTap: () => _form(p),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
              child: Row(children: [
                _thumb(p),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('${p.hasVariants ? '${'From'.tr} ' : ''}${rp(p.price)}  •  ${'Stock'.tr} ${p.stock == null ? 'unlimited'.tr : nf(p.stock!)}',
                        style: const TextStyle(color: muted, fontSize: 12.5)),
                    Text('{t} type(s)  •  {i} image(s)'.trf({'t': p.variants.length, 'i': p.images.length}), style: const TextStyle(color: muted, fontSize: 12)),
                    if (_isLow(p)) Text('Stock below min. order'.tr, style: TextStyle(color: Color(0xFFEA580C), fontSize: 12, fontWeight: FontWeight.w600)),
                    if (!p.active) Text('Inactive'.tr, style: TextStyle(color: Colors.red, fontSize: 12, fontWeight: FontWeight.w600)),
                  ]),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'edit') {
                      _form(p);
                    } else if (v == 'stock') {
                      _addStock(p);
                    } else if (v == 'toggle') {
                      // ... (tetap)
                    } else {
                      _delete(p);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'edit', child: Text('Edit'.tr)),
                    PopupMenuItem(value: 'stock', enabled: p.stock != null, child: Text('Add stock'.tr)),
                    PopupMenuItem(value: 'toggle', child: Text(p.active ? 'Deactivate'.tr : 'Activate'.tr)),
                    PopupMenuItem(value: 'del', child: Text('Delete'.tr, style: TextStyle(color: Colors.red))),
                  ],
                ),
              ]),
            ),
          ),
        ),
      );

  Widget _catDrop() => FutureBuilder<List>(
        future: cats,
        builder: (_, s) {
          final l = s.data ?? [];
          return Container(
            width: 150,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: cardDeco(10),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int?>(
                value: cat,
                isExpanded: true,
                style: const TextStyle(fontSize: 13, color: ink),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text('All categories'.tr, overflow: TextOverflow.ellipsis)),
                  for (final c in l) DropdownMenuItem<int?>(value: c['id'] as int, child: Text(c['name'], overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => cat = v),
              ),
            ),
          );
        },
      );

  Widget _products() => _section(
        'Search products'.tr,
        const [('all', 'All'), ('active', 'Active'), ('inactive', 'Inactive'), ('low', 'Low stock'), ('out', 'Out of stock')],
        (l) {
          final rows = l.map((e) => Product.fromMap(e)).where((p) {
            if (flt == 'active' && !p.active) return false;
            if (flt == 'inactive' && p.active) return false;
            if (flt == 'low' && !_isLow(p)) return false;
            if (flt == 'out' && p.ready) return false;
            if (cat != null && p.categoryId != cat) return false;
            return q.isEmpty || p.name.toLowerCase().contains(q);
          }).toList();
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            Row(children: [
              Expanded(child: Text('{n} product(s)'.trf({'n': rows.length}), style: const TextStyle(color: muted))),
              FilledButton.icon(style: _btn, onPressed: () => _form(), icon: const Icon(Icons.add, size: 18), label: Text('Add Product'.tr)),
            ]),
            if (rows.isEmpty) Padding(padding: EdgeInsets.all(40), child: Center(child: Text('No products'.tr, style: TextStyle(color: muted)))),
            for (final p in rows) _productRow(p),
          ]);
        },
        extra: _catDrop(),
      );

  // ================= USERS (view + add admin) =================
  Future<void> _addAdmin() async {
    final d = await showDialog<Map<String, String>>(context: context, builder: (_) => const _AdminForm());
    if (d == null) return;

    final messenger = ScaffoldMessenger.of(context);
    void say(String m) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));

    final adminId = sb.auth.currentUser?.id;
    final adminRefresh = sb.auth.currentSession?.refreshToken;
    authLocked = true;

    final tmp = SupabaseClient(
      supabaseUrl.replaceAll(RegExp(r'/+$'), ''),
      supabaseAnonKey,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    try {
      final res = await tmp.auth.signUp(
        email: d['email']!,
        password: d['password']!,
        data: {'full_name': d['name'], 'company': 'PoPack'},
      );
      final uid = res.user?.id;
      if (uid == null) throw AuthException('Could not create the account'.tr);

      await Future.delayed(const Duration(milliseconds: 800));
      if (adminRefresh != null && sb.auth.currentUser?.id != adminId) {
        await sb.auth.setSession(adminRefresh); // kembalikan sesi admin
      }

      // Coba beberapa kali, lalu cek apakah perannya benar-benar sudah admin
      var ok = false;
      String? lastErr;
      for (var k = 0; k < 5 && !ok; k++) {
        try {
          await sb.rpc('admin_set_role', params: {'uid': uid, 'new_role': 'admin'});
        } on PostgrestException catch (e) {
          lastErr = e.message;
        }
        await Future.delayed(const Duration(milliseconds: 700));
        final p = await sb.from('profiles').select('role').eq('id', uid).maybeSingle();
        ok = p?['role'] == 'admin';
      }
      say(ok
          ? 'Admin account created'.tr
          : 'Account created, but it could not be made an admin{e}'.trf({'e': lastErr != null ? ': $lastErr' : ''}));
    } on AuthException catch (e) {
      say(e.message);
    } on PostgrestException catch (e) {
      say(e.message);
    } catch (e) {
      say('Failed: {e}'.trf({'e': e}));
    } finally {
      await tmp.dispose();
      authLocked = false;
    }
    if (mounted) _reload();
  }

  Widget _users() => _section(
        'Search name / company'.tr,
        const [('all', 'All'), ('admin', 'Admin'), ('customer', 'Customer')],
        (l) {
          final me = sb.auth.currentUser?.id;
          final rows = l.where((u) {
            final isAdmin = u['role'] == 'admin';
            if (flt == 'admin' && !isAdmin) return false;
            if (flt == 'customer' && isAdmin) return false;
            return q.isEmpty || '${u['full_name'] ?? ''} ${u['company'] ?? ''} ${u['phone'] ?? ''}'.toLowerCase().contains(q);
          }).toList();
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            Row(children: [
              Expanded(child: Text('{n} user(s)'.trf({'n': rows.length}), style: const TextStyle(color: muted))),
              FilledButton.icon(style: _btn, onPressed: _addAdmin, icon: const Icon(Icons.person_add_alt, size: 18), label: Text('Add Admin'.tr)),
            ]),
            if (rows.isEmpty) Padding(padding: EdgeInsets.all(40), child: Center(child: Text('No users'.tr, style: TextStyle(color: muted)))),
            for (final u in rows) _userRow(u, me),
          ]);
        },
      );

  Widget _userRow(Map u, String? me) {
    final isAdmin = u['role'] == 'admin';
    final name = ((u['full_name'] ?? '') as String).trim();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: cardDeco(10),
      child: ListTile(
        leading: CircleAvatar(
            backgroundColor: isAdmin ? const Color(0x1A1F3A8A) : const Color(0x1AE53935),
            child: Text(name.isEmpty ? '?' : name[0].toUpperCase(), style: TextStyle(color: isAdmin ? navy : brand, fontWeight: FontWeight.w800))),
        title: Text('${name.isEmpty ? '-' : name}${u['id'] == me ? ' (${'You'.tr})' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('${u['company'] ?? '-'} • ${u['phone'] ?? '-'}'),
        trailing: isAdmin
            ? _pill('Admin'.tr, navy)
            : (u['status'] == 'approved' ? _pill('Customer'.tr, muted) : _pill('Blocked'.tr, Colors.red)),
      ),
    );
  }

  // ================= REPORT (simple table) =================
  Widget _hdr(String t, {int flex = 1, bool right = false}) =>
      Expanded(flex: flex, child: Text(t.tr, textAlign: right ? TextAlign.right : TextAlign.left, style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700)));

  Widget _kpi(String label, String value, {int flex = 1}) => Expanded(
        flex: flex,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: muted, fontSize: 12.5)),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: ink))),
        ]),
      );

  Widget _report() => _section(
        'Search products'.tr,
        const [('all', 'All time'), ('today', 'Today'), ('7d', '7 days'), ('30d', '30 days')],
        (l) {
          final now = DateTime.now();
          final from = switch (flt) {
            'today' => DateTime(now.year, now.month, now.day),
            '7d' => now.subtract(const Duration(days: 7)),
            '30d' => now.subtract(const Duration(days: 30)),
            _ => null,
          };
          final agg = <String, List<num>>{};
          var orderCount = 0;
          for (final o in l) {
            if (from != null && DateTime.parse(o['created_at']).toLocal().isBefore(from)) continue;
            orderCount++;
            for (final i in (o['order_items'] as List)) {
              final a = agg.putIfAbsent('${i['products']?['name'] ?? '-'}', () => <num>[0, 0]);
              a[0] += i['qty'] as num;
              a[1] += (i['qty'] as num) * (i['price'] as num);
            }
          }
          num totalAmt = 0, totalQty = 0;
          for (final a in agg.values) {
            totalQty += a[0];
            totalAmt += a[1];
          }
          final rows = agg.entries.where((e) => q.isEmpty || e.key.toLowerCase().contains(q)).toList()
            ..sort((a, b) => b.value[1].compareTo(a.value[1]));
          final maxAmt = rows.isEmpty || rows.first.value[1] == 0 ? 1 : rows.first.value[1];
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: cardDeco(12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _kpi('Revenue'.tr, rpShort(totalAmt), flex: 3),
                _kpi('Items sold'.tr, nf(totalQty), flex: 2),
                _kpi('Orders'.tr, '$orderCount', flex: 2),
              ]),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: cardDeco(12),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                Container(
                  color: bg,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [_hdr('PRODUCT'.tr, flex: 5), _hdr('SOLD'.tr, flex: 2, right: true), _hdr('REVENUE'.tr, flex: 4, right: true)]),
                ),
                if (rows.isEmpty) Padding(padding: EdgeInsets.all(28), child: Text('No sales data yet'.tr, style: TextStyle(color: muted))),
                for (var k = 0; k < rows.length; k++) ...[
                  if (k > 0) const Divider(height: 1, color: line),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        flex: 5,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(rows[k].key, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(value: (rows[k].value[1] / maxAmt).toDouble(), minHeight: 4, backgroundColor: bg, color: brand),
                            ),
                          ]),
                        ),
                      ),
                      Expanded(flex: 2, child: Text(nf(rows[k].value[0]), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13.5))),
                      Expanded(
                        flex: 4,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(rpShort(rows[k].value[1]), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ]),
                  ),
                ],
              ]),
            ),
          ]);
        },
      );

  static const _titles = {'orders': 'Orders', 'products': 'Products', 'users': 'Users', 'report': 'Report'};

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text((_titles[widget.section] ?? 'Admin'.tr).tr), centerTitle: false, automaticallyImplyLeading: false),
        body: _wrap(switch (widget.section) {
          'products' => _products(),
          'users' => _users(),
          'report' => _report(),
          _ => _orders(),
        }),
      );
}

// ===== Add admin account form =====
class _AdminForm extends StatefulWidget {
  const _AdminForm();
  @override
  State<_AdminForm> createState() => _AdminFormState();
}

class _AdminFormState extends State<_AdminForm> {
  final key = GlobalKey<FormState>();
  final name = TextEditingController(), email = TextEditingController(), pass = TextEditingController();

  InputDecoration _d(String l) => InputDecoration(labelText: l, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)));

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Add Admin Account'.tr),
        content: SizedBox(
          width: 400,
          child: Form(
            key: key,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: name, decoration: _d('Full name'.tr), validator: (v) => (v == null || v.trim().isEmpty) ? 'Required'.tr : null),
              const SizedBox(height: 12),
              TextFormField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: _d('Email'.tr),
                  validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v?.trim() ?? '') ? null : 'Invalid email format'.tr),
              const SizedBox(height: 12),
              TextFormField(
                  controller: pass,
                  obscureText: true,
                  decoration: _d('Password (min. 8 characters)'.tr),
                  validator: (v) => (v == null || v.length < 8) ? 'At least 8 characters'.tr : null),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel'.tr)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: brand),
            onPressed: () {
              if (!key.currentState!.validate()) return;
              Navigator.pop(context, {'name': name.text.trim(), 'email': email.text.trim(), 'password': pass.text});
            },
            child: Text('Create Admin'.tr),
          ),
        ],
      );
}

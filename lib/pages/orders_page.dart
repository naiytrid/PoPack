import '../i18n.dart';
import 'dart:async';
import '../skeleton.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import '../core.dart';
import '../widgets.dart';
import 'auth_page.dart';
import 'home_shell.dart';
import '../fx.dart';
import '../receipt.dart';
import '../invoice.dart';
import '../payment.dart';

// ---------------------------------------------------------------------
// Data & helper
// ---------------------------------------------------------------------

const _select = 'id,status,created_at,cancel_reason,payment_proof_path,payment_status,payment_note,delivery_method,ship_address,shipping_fee,'
    'order_items(qty,price,variant_name,products(name,image_url,product_images(url,position))),'
    'order_status_log(status,note,created_at)';

const _filters = <(String, String)>[
  ('all', 'All'),
  ('pending', 'Submitted'),
  ('approved', 'Ordered'),
  ('processing', 'Processing'),
  ('completed', 'Completed'),
  ('cancel', 'Cancelled / Rejected'),
];

bool _match(String f, String s) => switch (f) {
      'all' => true,
      'cancel' => s == 'cancel_requested' || s == 'cancelled' || s == 'rejected',
      _ => s == f,
    };

/// Customers can cancel while the order is Submitted, or Ordered but not yet paid
/// (no payment proof uploaded). Once the proof is uploaded or the order is processing, it cannot be cancelled.
bool _canCancel(Map o) => o['status'] == 'pending' || (o['status'] == 'approved' && !hasProof(o));

String _code(Map o) => orderCode(o);

String _fmt(dynamic iso) {
  final d = DateTime.tryParse('$iso')?.toLocal();
  return d == null ? '' : d.toString().substring(0, 16);
}

num _totalOf(Map o) => grandTotal(o);

String _nameOf(Map i) {
  final name = '${i['products']?['name'] ?? '-'}';
  final vn = i['variant_name'];
  return (vn is String && vn.isNotEmpty && vn != name) ? '$name • $vn' : name;
}

String? _imgOf(Map i) {
  final p = i['products'];
  if (p is! Map) return null;
  final imgs = [...((p['product_images'] as List?) ?? const [])]
    ..sort((a, b) => ((a['position'] ?? 0) as num).compareTo((b['position'] ?? 0) as num));
  if (imgs.isNotEmpty) return '${imgs.first['url']}';
  final legacy = p['image_url'];
  return (legacy is String && legacy.isNotEmpty) ? legacy : null;
}

List<Map<String, dynamic>> _logOf(Map o) {
  final l = [for (final e in ((o['order_status_log'] as List?) ?? const [])) Map<String, dynamic>.from(e as Map)];
  l.sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
  return l;
}

IconData _icon(String s) => switch (s) {
      'pending' => Icons.hourglass_top_rounded,
      'approved' => Icons.assignment_turned_in_outlined,
      'processing' => Icons.autorenew_rounded,
      'completed' => Icons.verified_outlined,
      'cancel_requested' => Icons.undo_rounded,
      'cancelled' => Icons.cancel_outlined,
      _ => Icons.block_outlined,
    };

const _hint = {
  'pending': 'Waiting for our admin to review your order and confirm the shipping fee. You can still cancel.',
  'approved': 'Your order is approved. Please pay the total shown below, then upload your payment proof. You can still cancel until you upload the proof.',
  'processing': 'Your order is being processed and can no longer be cancelled.',
  'completed': 'Your order is completed.',
  'cancel_requested': 'Your cancellation request is waiting for admin approval.',
  'cancelled': 'This order has been cancelled.',
  'rejected': 'This order was rejected by the admin.',
};

/// Fallback for unknown status codes: 'some_status' -> 'Some status'.
String _prettyStep(String s) {
  final t = s.replaceAll('_', ' ').trim();
  return t.isEmpty ? s : t[0].toUpperCase() + t.substring(1);
}

const _stepLabel = {
  'pending': 'Order submitted',
  'approved': 'Order approved, awaiting payment',
  'processing': 'Order processing',
  'completed': 'Order completed',
  'cancel_requested': 'Cancellation requested',
  'cancelled': 'Order cancelled',
  'rejected': 'Order rejected',
  'cancel_rejected': 'Cancellation rejected by admin',
  'payment_uploaded': 'Payment proof uploaded',
  'payment_rejected': 'Payment proof rejected',
};

// ---------------------------------------------------------------------
// Cancellation reasons (wholesale ordering from the factory)
// ---------------------------------------------------------------------

const _reasons = [
  'Chose the wrong product or type',
  'The quantity needs to be changed',
  'Internal budget / purchase approval not granted yet',
  'Production or project postponed / cancelled',
  'Specification (size / material) does not fit our needs',
  'Duplicate order',
  'Other',
];

Future<String?> askCancelReason(BuildContext context, {required bool direct}) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _ReasonSheet(direct: direct),
    );

/// The cancellation is sent to the admin for approval.
Future<bool> cancelOrder(BuildContext context, Map o) async {
  const direct = false;
  final reason = await askCancelReason(context, direct: direct);
  if (reason == null || !context.mounted) return false;
  final ok = await confirmAction(
    context,
    title: direct ? 'Cancel this order?'.tr : 'Request cancellation?'.tr,
    message: direct ? 'The order is cancelled right away and the stock is returned.'.tr : 'Your request will be sent to the admin for approval.'.tr,
    confirmText: direct ? 'Yes, cancel'.tr : 'Yes, request'.tr,
    danger: true,
  );
  if (!ok || !context.mounted) return false;
  try {
    await sb.rpc('request_cancel', params: {'oid': o['id'], 'reason': reason});
    if (context.mounted) toast(context, direct ? 'Order cancelled'.tr : 'Cancellation request sent, waiting for admin approval'.tr);
    return true;
  } on PostgrestException catch (e) {
    if (context.mounted) toast(context, e.message);
    return false;
  }
}

Future<void> pickAndUploadProof(BuildContext context, Map o) async {
  await uploadPaymentProof(context, '${o['id']}');
}

bool _needsProof(Map o) => o['status'] == 'approved' && !shippingPending(o);

class _ReasonSheet extends StatefulWidget {
  final bool direct;
  const _ReasonSheet({required this.direct});
  @override
  State<_ReasonSheet> createState() => _ReasonSheetState();
}

class _ReasonSheetState extends State<_ReasonSheet> {
  String? sel;
  String? err;
  final other = TextEditingController();

  @override
  void dispose() {
    other.dispose();
    super.dispose();
  }

  void _submit() {
    if (sel == null) {
      setState(() => err = 'Choose one reason'.tr);
      return;
    }
    if (sel == 'Other') {
      final t = other.text.trim();
      if (t.length < 5) {
        setState(() => err = 'Write your reason (at least 5 characters)'.tr);
        return;
      }
      Navigator.pop(context, 'Other: $t');
      return;
    }
    Navigator.pop(context, sel);
  }

  Widget _tile(String r) {
    final on = sel == r;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() {
        sel = r;
        err = null;
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: Icon(on ? Icons.radio_button_checked : Icons.radio_button_unchecked, key: ValueKey(on), color: on ? brand : muted, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(r.tr, style: TextStyle(fontSize: 14, fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: ink, height: 1.3))),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.direct ? 'Cancel this order?'.tr : 'Request cancellation'.tr, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                widget.direct ? 'Choose a reason. The order is cancelled right away.'.tr : 'Choose a reason. An admin will review your request.'.tr,
                style: const TextStyle(color: muted, fontSize: 13, height: 1.35),
              ),
              const SizedBox(height: 10),
              for (final r in _reasons) _tile(r),
              if (sel == 'Other')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: TextField(
                    controller: other,
                    autofocus: true,
                    maxLines: 3,
                    maxLength: 200,
                    decoration: InputDecoration(
                      hintText: 'Write your reason...'.tr,
                      filled: true,
                      fillColor: bg,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                    ),
                  ),
                ),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(err!, style: const TextStyle(color: Colors.red, fontSize: 12.5))),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: Text('Back'.tr))),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: Colors.red, minimumSize: const Size.fromHeight(48)),
                    onPressed: _submit,
                    child: Text(widget.direct ? 'Cancel Order'.tr : 'Send Request'.tr),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      );
}

// ---------------------------------------------------------------------
// Tab "Riwayat" (daftar pesanan + filter)
// ---------------------------------------------------------------------

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  late final StreamSubscription _sub;
  late Future<List> fut = _load();
  String flt = 'all';

  @override
  void initState() {
    super.initState();
    _sub = sb.auth.onAuthStateChange.listen((_) => _reload());
    sync.addListener(_reload); // otomatis ikut berubah saat admin mengubah status
  }

  @override
  void dispose() {
    sync.removeListener(_reload);
    _sub.cancel();
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        fut = _load();
      });
    }
  }

  Future<List> _load() async {
    final u = sb.auth.currentUser;
    if (u == null) return [];
    return await sb.from('orders').select(_select).eq('user_id', u.id).order('created_at', ascending: false);
  }

  Future<void> _open(Map o) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailPage('${o['id']}')));
    _reload();
  }

  Future<void> _cancel(Map o) async {
    await cancelOrder(context, o);
    _reload();
  }

  Future<void> _upload(Map o) async {
    await uploadPaymentProof(context, '${o['id']}');
    _reload();
  }

  Widget _chip(String label, bool sel, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(label.tr),
          selected: sel,
          showCheckmark: false,
          onSelected: (_) {
            FocusManager.instance.primaryFocus?.unfocus(); // tutup keyboard
            onTap();
          },
          backgroundColor: Colors.white,
          selectedColor: brand,
          side: BorderSide(color: sel ? brand : line),
          labelStyle: TextStyle(color: sel ? Colors.white : ink, fontWeight: FontWeight.w600, fontSize: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
      );

  Widget _login() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: cardShadow),
              child: const Icon(Icons.receipt_long_outlined, size: 52, color: brand)),
          const SizedBox(height: 16),
          Text('Sign in to see your order history'.tr, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: brand, minimumSize: const Size(220, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthPage())),
            child: Text('Sign In / Sign Up'.tr),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final logged = sb.auth.currentUser != null;
    return Scaffold(
      appBar: AppBar(title: Text('Order History'.tr), centerTitle: false, automaticallyImplyLeading: false),
      body: !logged
          ? _login()
          : FutureBuilder<List>(
              future: fut,
              builder: (_, s) {
                if (s.hasError) return Center(child: Text('Failed to load: {e}'.trf({'e': s.error})));
                if (!s.hasData) return const CardListSkeleton();
                final all = s.data!;
                final rows = all.where((o) => _match(flt, o['status'])).toList();
                int cnt(String f) => all.where((o) => _match(f, o['status'])).length;
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(children: [
                      SizedBox(
                        height: 54,
                        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(12, 10, 12, 8), children: [
                          for (final f in _filters)
                            _chip(f.$1 != 'all' && cnt(f.$1) > 0 ? '${f.$2.tr} (${cnt(f.$1)})' : f.$2, flt == f.$1, () => setState(() => flt = f.$1)),
                        ]),
                      ),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: () async {
                            _reload();
                            await fut;
                          },
                          child: rows.isEmpty
                              ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                                  const SizedBox(height: 60),
                                  EmptyState(Icons.receipt_long_outlined, flt == 'all' ? 'No orders yet'.tr : 'No orders with this status'.tr,
                                      sub: flt == 'all' ? 'Your orders will appear here'.tr : null),
                                  if (flt == 'all')
                                    Center(
                                      child: OutlinedButton(
                                        style: OutlinedButton.styleFrom(foregroundColor: brand, side: const BorderSide(color: brand)),
                                        onPressed: () => HomeShell.tab.value = 1,
                                        child: Text('Browse Products'.tr),
                                      ),
                                    ),
                                ])
                              : ListView.builder(
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.only(bottom: 24),
                                  itemCount: rows.length,
                                  itemBuilder: (_, i) => FadeSlideInTile(
                                    index: i,
                                    child: _OrderTile(o: rows[i], onOpen: () => _open(rows[i]), onCancel: () => _cancel(rows[i]), onUpload: () => _upload(rows[i])),
                                  ),
                                ),
                        ),
                      ),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}

/// Fades in gently when the list opens.
class FadeSlideInTile extends StatelessWidget {
  final Widget child;
  final int index;
  const FadeSlideInTile({super.key, required this.child, required this.index});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: Duration(milliseconds: 280 + (index % 6) * 50),
        curve: Curves.easeOutCubic,
        builder: (_, v, ch) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, (1 - v) * 16), child: ch)),
        child: child,
      );
}

class _Thumb extends StatelessWidget {
  final String? url;
  final double size;
  const _Thumb(this.url, this.size);
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: size,
          height: size,
          color: const Color(0xFFF3F4F6),
          child: (url == null || url!.isEmpty)
              ? const Icon(Icons.inventory_2_outlined, color: Color(0xFF9CA3AF))
              : Image.network(url!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Color(0xFF9CA3AF))),
        ),
      );
}

class _OrderTile extends StatelessWidget {
  final Map o;
  final VoidCallback onOpen, onCancel, onUpload;
  const _OrderTile({required this.o, required this.onOpen, required this.onCancel, required this.onUpload});

  @override
  Widget build(BuildContext context) {
    final items = (o['order_items'] as List);
    final s = o['status'] as String;
    final c = statusColor(s);
    final first = items.isEmpty ? null : items.first as Map;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      clipBehavior: Clip.antiAlias,
      decoration: cardDeco(14),
      child: Material(
        color: Colors.white,
        child: InkWell(
          onTap: onOpen,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(color: c.withAlpha(28), borderRadius: BorderRadius.circular(10)),
                  child: Icon(_icon(s), size: 18, color: c),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Order #{c}'.trf({'c': _code(o)}), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                    Text(_fmt(o['created_at']), style: const TextStyle(color: muted, fontSize: 12)),
                  ]),
                ),
                StatusPill(s),
              ]),
            ),
            const Divider(height: 1, color: line),
            if (first != null)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Thumb(_imgOf(first), 64),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_nameOf(first), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.3)),
                      const SizedBox(height: 4),
                      Text('${nf(first['qty'] as num)} × ${rp(first['price'] as num)}', style: const TextStyle(color: muted, fontSize: 12.5)),
                      if (items.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('+{n} more product(s)'.trf({'n': items.length - 1}), style: const TextStyle(color: navy, fontSize: 12.5, fontWeight: FontWeight.w600)),
                        ),
                    ]),
                  ),
                ]),
              ),
            Container(
              color: bg,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(shippingPending(o) ? 'Subtotal (shipping pending)'.tr : 'Total ({n} product(s))'.trf({'n': items.length}), style: const TextStyle(color: muted, fontSize: 13)),
                Text(rp(_totalOf(o)), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
              child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (_needsProof(o))
                  TextButton(
                    onPressed: onUpload,
                    child: Text(hasProof(o) ? 'Replace Proof'.tr : 'Upload Proof'.tr,
                        style: const TextStyle(color: navy, fontWeight: FontWeight.w700)),
                  ),
                if (_canCancel(o))
                  TextButton(onPressed: onCancel, child: Text('Request Cancel'.tr, style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700))),
                TextButton(onPressed: onOpen, child: Text('View Details'.tr, style: TextStyle(color: brand, fontWeight: FontWeight.w700))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Order detail page (timeline + cancel button)
// ---------------------------------------------------------------------

class OrderDetailPage extends StatefulWidget {
  final String id;
  const OrderDetailPage(this.id, {super.key});
  @override
  State<OrderDetailPage> createState() => _OrderDetailPageState();
}

class _OrderDetailPageState extends State<OrderDetailPage> {
  late Future<Map<String, dynamic>> fut = _load();

  Future<Map<String, dynamic>> _load() async => await sb.from('orders').select(_select).eq('id', widget.id).single();

  void _reload() {
    if (mounted) {
      setState(() {
        fut = _load();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    sync.addListener(_reload);
  }

  @override
  void dispose() {
    sync.removeListener(_reload);
    super.dispose();
  }

  Widget _card(String title, Widget child) => Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        padding: const EdgeInsets.all(16),
        decoration: cardDeco(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 12),
          child,
        ]),
      );

  bool pdfBusy = false;

  Future<void> _pdf(Map o, {required bool print}) async {
    if (pdfBusy) return;
    setState(() => pdfBusy = true);
    try {
      print ? await printReceipt(context, o) : await downloadReceipt(context, o);
    } finally {
      if (mounted) setState(() => pdfBusy = false);
    }
  }

  Widget _docRow(String title, String sub, {required VoidCallback onPrint, required VoidCallback onDownload}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          const SizedBox(height: 2),
          Text(sub, style: const TextStyle(color: muted, fontSize: 12.5, height: 1.4)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: brand, side: const BorderSide(color: brand)),
                onPressed: pdfBusy ? null : onPrint,
                icon: const Icon(Icons.print_outlined, size: 18),
                label: Text('Print'.tr),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44), backgroundColor: brand),
                onPressed: pdfBusy ? null : onDownload,
                icon: pdfBusy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.download_outlined, size: 18),
                label: Text('Download'.tr),
              ),
            ),
          ]),
        ],
      );

  Future<void> _invoice(Map o, {required bool print}) async {
    if (pdfBusy) return;
    setState(() => pdfBusy = true);
    try {
      final id = '${o['id']}';
      print ? await printInvoice(context, id) : await downloadInvoice(context, id);
    } finally {
      if (mounted) setState(() => pdfBusy = false);
    }
  }

  Widget _receiptCard(Map o) {
    final st = '${o['status']}';
    if (!canInvoice(st) && !canPrintReceipt(st)) return const SizedBox.shrink();
    return _card(
      'Documents'.tr,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (canInvoice(st))
          _docRow('Invoice'.tr, 'Invoice with the final total, including shipping, and payment instructions.'.tr,
              onPrint: () => _invoice(o, print: true), onDownload: () => _invoice(o, print: false)),
        if (canInvoice(st) && canPrintReceipt(st)) const Divider(height: 28, color: line),
        if (canPrintReceipt(st))
          _docRow('Order receipt'.tr, 'Official proof of your approved order, for your records.'.tr,
              onPrint: () => _pdf(o, print: true), onDownload: () => _pdf(o, print: false)),
      ]),
    );
  }

  Widget _bankLine(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 120, child: Text(k, style: const TextStyle(color: muted, fontSize: 13))),
          Expanded(child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
        ]),
      );

  Widget _paymentCard(Map o) {
    if (o['status'] != 'approved') return const SizedBox.shrink();
    final String? path = o['payment_proof_path'] as String?;
    final has = hasProof(o) && path != null && path.isNotEmpty;
    final rejected = o['payment_status'] == 'rejected';
    return _card(
      'Payment'.tr,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: brand.withAlpha(14), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text('Amount to transfer'.tr, style: TextStyle(fontWeight: FontWeight.w700)),
            Text(rp(grandTotal(o)), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: brand)),
          ]),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: EdgeInsets.only(top: 4, bottom: 10),
          child: Text('Please transfer exactly this amount (products + shipping).'.tr, style: TextStyle(color: muted, fontSize: 12.5)),
        ),
        _bankLine('Beneficiary'.tr, bankBeneficiary),
        _bankLine('Bank'.tr, bankName),
        _bankLine('Account number'.tr, bankAccountNo),
        if (rejected) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0x1ADC2626), borderRadius: BorderRadius.circular(10)),
            child: Text(
              'Your last payment proof was rejected{r}. Please upload a new one.'.trf({'r': '${o['payment_note'] ?? ''}'.isEmpty ? '' : ': ${o['payment_note']}'}),
              style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 12.5, height: 1.4),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          has
              ? 'Proof uploaded, waiting for the admin to confirm. You can replace it if there was a mistake, but the order can no longer be cancelled.'.tr
              : 'After paying, upload a photo of your payment proof. You can still cancel the order until you upload it.'.tr,
          style: const TextStyle(color: muted, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 12),
        Row(children: [
          if (has) ...[
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), foregroundColor: navy),
                onPressed: () => showProofDialog(context, path),
                child: Text('View proof'.tr),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), backgroundColor: brand),
              onPressed: () async {
                await uploadPaymentProof(context, '${o['id']}');
                _reload();
              },
              child: Text(has ? 'Replace proof'.tr : 'Upload proof'.tr),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _deliveryCard(Map o) {
    final delivery = isDelivery(o);
    final fee = shippingFeeOf(o) ?? 0;
    return _card(
      'Receiving method'.tr,
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(delivery ? Icons.local_shipping_outlined : Icons.store_mall_directory_outlined, size: 20, color: navy),
          const SizedBox(width: 8),
          Expanded(child: Text(deliveryLabel(o), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
        ]),
        const SizedBox(height: 6),
        Text(
          delivery ? ('${o['ship_address'] ?? ''}'.isEmpty ? '-' : '${o['ship_address']}') : companyAddress,
          style: const TextStyle(color: muted, fontSize: 13, height: 1.4),
        ),
        if (shippingPending(o) && '${o['status']}' != 'rejected' && '${o['status']}' != 'cancelled') ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0x1AF59E0B), borderRadius: BorderRadius.circular(10)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, size: 18, color: Color(0xFFB45309)),
              SizedBox(width: 8),
              Expanded(child: Text(deliveryNotice.tr, style: TextStyle(color: Color(0xFF92400E), fontSize: 12.5, height: 1.4))),
            ]),
          ),
        ],
        if (delivery && !shippingPending(o)) ...[
          const SizedBox(height: 8),
          Text('Shipping fee set by admin: {f}'.trf({'f': rp(fee)}), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        ],
      ]),
    );
  }

  Widget _banner(Map o) {
    final s = o['status'] as String;
    final c = statusColor(s);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: c.withAlpha(22), borderRadius: BorderRadius.circular(14), border: Border.all(color: c.withAlpha(70))),
      child: Row(children: [
        Icon(_icon(s), color: c, size: 30),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(statusText(s), style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 2),
            Text(_hint[s]?.tr ?? '', style: const TextStyle(color: ink, fontSize: 13, height: 1.35)),
            const SizedBox(height: 6),
            Text('#${_code(o)}  •  ${_fmt(o['created_at'])}', style: const TextStyle(color: muted, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }

  Widget _items(Map o) {
    final items = o['order_items'] as List;
    return _card(
      'Ordered products'.tr,
      Column(children: [
        for (var k = 0; k < items.length; k++) ...[
          if (k > 0) const Divider(height: 20, color: line),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Thumb(_imgOf(items[k] as Map), 56),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_nameOf(items[k] as Map), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.3)),
                const SizedBox(height: 3),
                Text('${nf(items[k]['qty'] as num)} × ${rp(items[k]['price'] as num)}', style: const TextStyle(color: muted, fontSize: 12.5)),
              ]),
            ),
            const SizedBox(width: 8),
            Text(rp((items[k]['qty'] as num) * (items[k]['price'] as num)), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          ]),
        ],
        const Divider(height: 24, color: line),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('Products'.tr, style: TextStyle(color: muted)),
          Text(rp(itemsTotal(o)), style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('Shipping'.tr, style: TextStyle(color: muted)),
          Text(
            !isDelivery(o) ? 'Free (pickup)'.tr : (shippingPending(o) ? 'Waiting for admin'.tr : rp(shippingFeeOf(o) ?? 0)),
            style: TextStyle(fontWeight: FontWeight.w600, color: shippingPending(o) ? const Color(0xFFEA580C) : ink),
          ),
        ]),
        const Divider(height: 24, color: line),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(shippingPending(o) ? 'Subtotal'.tr : 'Total'.tr, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(rp(_totalOf(o)), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: brand)),
        ]),
      ]),
    );
  }

  Widget _step(Map e, {required bool last}) {
    final s = '${e['status']}';
    final c = last ? (s == 'cancel_rejected' ? const Color(0xFFEA580C) : statusColor(s)) : muted;
    final note = '${e['note'] ?? ''}';
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 22,
          child: Column(children: [
            Container(width: 12, height: 12, margin: const EdgeInsets.only(top: 4), decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            if (!last) Expanded(child: Container(width: 2, color: line)),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: last ? 0 : 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_stepLabel[s]?.tr ?? _prettyStep(s), style: TextStyle(fontWeight: last ? FontWeight.w800 : FontWeight.w600, color: last ? ink : muted, fontSize: 13.5)),
              if (note.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 2), child: Text('Reason: {r}'.trf({'r': reasonText(note)}), style: const TextStyle(color: muted, fontSize: 12.5, height: 1.35))),
              Text(_fmt(e['created_at']), style: const TextStyle(color: muted, fontSize: 12)),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _timeline(Map o) {
    var log = _logOf(o);
    if (log.isEmpty) log = [{'status': o['status'], 'created_at': o['created_at']}];
    return _card('Status history'.tr, Column(children: [for (var k = 0; k < log.length; k++) _step(log[k], last: k == log.length - 1)]));
  }

  Widget _rejectedNote(Map o) {
    final log = _logOf(o);
    if (log.isEmpty || log.last['status'] != 'cancel_rejected') return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0x1AEA580C), borderRadius: BorderRadius.circular(14)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.info_outline, color: Color(0xFFEA580C), size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Your cancellation request was rejected by the admin. The order continues with status {s}.'.trf({'s': statusText('${o['status']}')}),
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
        future: fut,
        builder: (_, s) {
          final o = s.data;
          final status = o?['status'] as String?;
          return Scaffold(
            appBar: AppBar(title: Text('Order Details'.tr), centerTitle: false),
            body: s.hasError
                ? Center(child: Text('Failed to load: {e}'.trf({'e': s.error})))
                : o == null
                    ? const DetailSkeleton()
                    : Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                            _banner(o),
                            _rejectedNote(o),
                            if ('${o['cancel_reason'] ?? ''}'.isNotEmpty && (status == 'cancel_requested' || status == 'cancelled'))
                              _card(
                                '${o['cancel_reason']}'.startsWith('Admin: ') ? 'Cancelled by admin'.tr : 'Cancellation reason'.tr,
                                Text(reasonText('${o['cancel_reason']}'.replaceFirst('Admin: ', '')), style: const TextStyle(height: 1.4, fontSize: 13.5)),
                              ),
                            _items(o),
                            _deliveryCard(o),
                            _paymentCard(o),
                            _receiptCard(o),
                            _timeline(o),
                          ]),
                        ),
                      ),
            bottomNavigationBar: (o != null && _canCancel(o))
                ? SafeArea(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: const BoxDecoration(color: Colors.white, boxShadow: cardShadow),
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          foregroundColor: Colors.red,
                          side: const BorderSide(color: Colors.red),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () async {
                          await cancelOrder(context, o);
                          _reload();
                        },
                        child: Text('Request Cancellation'.tr, style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  )
                : null,
          );
        },
      );
}
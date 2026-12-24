import 'package:flutter/material.dart';
import '../skeleton.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import '../core.dart';
import '../fx.dart';
import '../geo.dart';
import '../invoice.dart';
import '../payment.dart';

const _select = 'id,status,created_at,cancel_reason,payment_proof_path,payment_status,payment_note,delivery_method,ship_address,distance_km,shipping_fee,'
    'profiles(full_name,company,phone,address),'
    'order_items(qty,price,variant_name,products(name)),'
    'order_status_log(status,note,created_at)';

/// Admin view of one order. For delivery orders the admin enters the shipping fee here
/// BEFORE approving; the customer then sees the final total (products + shipping).
class AdminOrderDetailPage extends StatefulWidget {
  final String id;
  const AdminOrderDetailPage(this.id, {super.key});
  @override
  State<AdminOrderDetailPage> createState() => _AdminOrderDetailPageState();
}

class _AdminOrderDetailPageState extends State<AdminOrderDetailPage> {
  late Future<Map<String, dynamic>> fut = _load();
  final feeCtl = TextEditingController();
  bool busy = false;
  bool invoiceBusy = false;

  double? estKm; // live distance estimate (used while the order is waiting for approval)
  bool estLoading = false;
  bool _estStarted = false;

  Future<Map<String, dynamic>> _load() async {
    final o = Map<String, dynamic>.from(await sb.from('orders').select(_select).eq('id', widget.id).single());
    if (!_estStarted && o['status'] == 'pending' && isDelivery(o) && o['distance_km'] == null) {
      _estStarted = true;
      _estimate('${o['ship_address'] ?? ''}');
    }
    return o;
  }

  Future<void> _estimate(String address) async {
    if (mounted) setState(() => estLoading = true);
    final km = await estimateDistanceFromAddress(address);
    if (mounted) {
      setState(() {
        estKm = km;
        estLoading = false;
      });
    }
  }

  void _reload() {
    if (mounted) setState(() => fut = _load());
  }

  @override
  void initState() {
    super.initState();
    sync.addListener(_reload);
  }

  @override
  void dispose() {
    sync.removeListener(_reload);
    feeCtl.dispose();
    super.dispose();
  }

  num? get _fee => feeCtl.text.trim().isEmpty ? null : num.tryParse(feeCtl.text.trim());

  Future<void> _run(Future<void> Function() act, {String? done}) async {
    setState(() => busy = true);
    try {
      await act();
      if (done != null && mounted) toast(context, done);
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
      _reload();
    }
  }

  Future<void> _setStatus(Map o, String status, {String? done}) =>
      _run(() async => await sb.rpc('admin_set_order_status', params: {'oid': o['id'], 'new_status': status}), done: done);

  Future<void> _approve(Map o) async {
    final delivery = isDelivery(o);
    final fee = _fee;
    if (delivery && fee == null) {
      toast(context, 'Enter the shipping fee first (use 0 for free shipping)');
      return;
    }
    final total = itemsTotal(o) + (delivery ? fee! : 0);
    final ok = await confirmAction(
      context,
      title: 'Approve this order?',
      message: delivery
          ? 'Shipping fee ${rp(fee!)}. The customer will pay ${rp(total)} (products + shipping). The shipping fee cannot be changed after approval.'
          : 'Pickup order. The customer will pay ${rp(total)}.',
      confirmText: 'Approve',
    );
    if (!ok || !mounted) return;
    await _run(() async => await sb.rpc('admin_approve_order', params: {'oid': o['id'], 'fee': delivery ? fee : 0, 'distance': delivery ? (estKm ?? o['distance_km']) : null}), done: 'Order approved');
  }

  Future<void> _cancelWithReason(Map o) async {
    final reason = await askReason(context, title: 'Cancel this order?', hint: 'Reason (the customer will see this)', confirmText: 'Cancel order');
    if (reason == null || !mounted) return;
    await _run(() async => await sb.rpc('admin_cancel_order', params: {'oid': o['id'], 'reason': reason}), done: 'Order cancelled');
  }

  Future<void> _rejectProof(Map o) async {
    final c = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reject payment proof'),
        content: TextField(controller: c, autofocus: true, maxLines: 3, decoration: const InputDecoration(hintText: 'Reason (the customer will see this)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    c.dispose();
    if (reason == null || !mounted) return;
    if (reason.isEmpty) {
      toast(context, 'A reason is required');
      return;
    }
    await _run(() async => await sb.rpc('admin_reject_payment', params: {'oid': o['id'], 'reason': reason}), done: 'Proof rejected');
  }

  Future<void> _invoice(Map o, {required bool print}) async {
    if (invoiceBusy) return;
    setState(() => invoiceBusy = true);
    try {
      final id = '${o['id']}';
      if (print) {
        await printInvoice(context, id);
      } else {
        await downloadInvoice(context, id);
      }
    } finally {
      if (mounted) setState(() => invoiceBusy = false);
    }
  }

  // ---------- UI pieces ----------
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

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 96, child: Text(k, style: const TextStyle(color: muted, fontSize: 13))),
          Expanded(child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
        ]),
      );

  String _name(Map i) {
    final name = '${i['products']?['name'] ?? '-'}';
    final vn = i['variant_name'];
    return (vn is String && vn.isNotEmpty && vn != name) ? '$name • $vn' : name;
  }

  Widget _banner(Map o) {
    final s = '${o['status']}';
    final c = statusColor(s);
    final label = (s == 'approved' && hasProof(o)) ? 'Payment proof received' : statusText(s, admin: true);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: c.withAlpha(22), borderRadius: BorderRadius.circular(14), border: Border.all(color: c.withAlpha(70))),
      child: Row(children: [
        Icon(Icons.receipt_long_outlined, color: c, size: 30),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 4),
            Text('#${orderCode(o)}  •  ${DateTime.parse('${o['created_at']}').toLocal().toString().substring(0, 16)}', style: const TextStyle(color: muted, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }

  Widget _customer(Map o) {
    final who = (o['profiles'] as Map?) ?? const {};
    return _card(
      'Customer',
      Column(children: [
        _kv('Name', '${o['ship_name'] ?? who['full_name'] ?? ''}'),
        _kv('Company', '${who['company'] ?? ''}'),
        _kv('Phone', '${o['ship_phone'] ?? who['phone'] ?? ''}'),
      ]),
    );
  }

  Widget _receiving(Map o) {
    final delivery = isDelivery(o);
    final km = (o['distance_km'] as num?) ?? estKm;
    return _card(
      'Receiving method',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(delivery ? Icons.local_shipping_outlined : Icons.store_mall_directory_outlined, size: 20, color: navy),
          const SizedBox(width: 8),
          Expanded(child: Text(deliveryLabel(o), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
        ]),
        const SizedBox(height: 8),
        if (!delivery)
          const Text('The customer picks the order up at $companyAddress', style: TextStyle(color: muted, fontSize: 13, height: 1.4))
        else ...[
          _kv('Deliver to', '${o['ship_address'] ?? ''}'),
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.route_outlined, size: 20, color: navy),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(estLoading ? 'Calculating distance...' : (km == null ? 'Distance estimate unavailable' : 'Estimated distance: ${fmtKm(km)}'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  const SizedBox(height: 2),
                  Text(
                    km == null
                        ? 'The address could not be located automatically. Decide the shipping fee manually.'
                        : 'From PT Compotec International (Kedung Halang, Bogor). This is only an estimate to help you decide, the shipping fee is entered manually.',
                    style: const TextStyle(color: muted, fontSize: 12.5, height: 1.4),
                  ),
                ]),
              ),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _items(Map o) {
    final items = o['order_items'] as List;
    final fee = shippingFeeOf(o);
    final editing = isDelivery(o) && o['status'] == 'pending';
    final preview = itemsTotal(o) + (editing ? (_fee ?? 0) : (fee ?? 0));
    return _card(
      'Ordered products',
      Column(children: [
        for (var k = 0; k < items.length; k++) ...[
          if (k > 0) const Divider(height: 20, color: line),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_name(items[k] as Map), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 2),
                Text('${nf(items[k]['qty'] as num)} × ${rp(items[k]['price'] as num)}', style: const TextStyle(color: muted, fontSize: 12.5)),
              ]),
            ),
            Text(rp((items[k]['qty'] as num) * (items[k]['price'] as num)), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          ]),
        ],
        const Divider(height: 24, color: line),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Products', style: TextStyle(color: muted)),
          Text(rp(itemsTotal(o)), style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Shipping', style: TextStyle(color: muted)),
          Text(
            !isDelivery(o)
                ? 'Free (pickup)'
                : (editing ? (_fee == null ? 'Not set yet' : rp(_fee!)) : rp(fee ?? 0)),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ]),
        const Divider(height: 24, color: line),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Total to pay', style: TextStyle(fontWeight: FontWeight.w700)),
          Text(rp(preview), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: brand)),
        ]),
      ]),
    );
  }

  Widget _shippingFee(Map o) {
    if (!isDelivery(o) || o['status'] != 'pending') return const SizedBox.shrink();
    return _card(
      'Shipping fee',
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text(
          'Calculate the shipping fee yourself and enter it below. The customer will see the total including shipping and transfer exactly that amount.',
          style: TextStyle(color: muted, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: feeCtl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Shipping fee',
            prefixText: 'IDR ',
            helperText: 'Enter 0 for free shipping',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: brand, width: 1.5)),
          ),
        ),
      ]),
    );
  }

  Widget _payment(Map o) {
    if (!hasProof(o)) return const SizedBox.shrink();
    return _card(
      'Payment proof',
      Row(children: [
        const Expanded(child: Text('The customer uploaded a payment proof. Check that the amount matches the total to pay.', style: TextStyle(color: muted, fontSize: 13, height: 1.4))),
        const SizedBox(width: 10),
        OutlinedButton(onPressed: () => showProofDialog(context, '${o['payment_proof_path']}'), child: const Text('View proof')),
      ]),
    );
  }

  Widget _invoiceCard(Map o) {
    if (!canInvoice('${o['status']}')) return const SizedBox.shrink();
    return _card(
      'Invoice',
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), foregroundColor: brand, side: const BorderSide(color: brand)),
            onPressed: invoiceBusy ? null : () => _invoice(o, print: true),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Print'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44), backgroundColor: brand),
            onPressed: invoiceBusy ? null : () => _invoice(o, print: false),
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('Download'),
          ),
        ),
      ]),
    );
  }

  Widget? _bottomBar(Map o) {
    FilledButton big(String t, VoidCallback? onTap, {Color color = const Color(0xFF16A34A)}) => FilledButton(
          style: FilledButton.styleFrom(backgroundColor: color, minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          onPressed: busy ? null : onTap,
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
        );
    OutlinedButton small(String t, VoidCallback? onTap, Color color) => OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: color, side: BorderSide(color: color), minimumSize: const Size.fromHeight(42), padding: const EdgeInsets.symmetric(horizontal: 8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          onPressed: busy ? null : onTap,
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5))),
        );
    // Primary action on top (full width), secondary actions side by side underneath.
    Widget? main;
    final List<Widget> side = [];
    switch ('${o['status']}') {
      case 'pending':
        main = big('Approve order', () => _approve(o));
        side.add(small('Reject', () => _setStatus(o, 'rejected', done: 'Order rejected'), Colors.red));
      case 'approved':
        main = big('Confirm & Process', hasProof(o) ? () => _setStatus(o, 'processing', done: 'Order is now processing') : null);
        if (hasProof(o)) side.add(small('Reject proof', () => _rejectProof(o), const Color(0xFFEA580C)));
        side.add(small('Cancel order', () => _cancelWithReason(o), Colors.red));
      case 'processing':
        main = big('Mark as completed', () => _setStatus(o, 'completed', done: 'Order completed'));
      case 'cancel_requested':
        main = big('Approve cancel', () => _setStatus(o, 'cancelled', done: 'Order cancelled'), color: Colors.red);
        side.add(small('Reject cancel', () => _setStatus(o, 'reject_cancel', done: 'Cancellation rejected'), navy));
      default:
        return null;
    }
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: const BoxDecoration(color: Colors.white, boxShadow: cardShadow),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          main,
          if (side.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(children: [
              for (var i = 0; i < side.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: side[i]),
              ],
            ]),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
        future: fut,
        builder: (_, s) {
          final o = s.data;
          return Scaffold(
            appBar: AppBar(title: const Text('Order Details'), centerTitle: false),
            body: s.hasError
                ? Center(child: Text('Failed to load: ${s.error}'))
                : o == null
                    ? const DetailSkeleton()
                    : Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                            _banner(o),
                            if ('${o['cancel_reason'] ?? ''}'.isNotEmpty && (o['status'] == 'cancel_requested' || o['status'] == 'cancelled'))
                              _card('Cancellation reason', Text('${o['cancel_reason']}', style: const TextStyle(height: 1.4, fontSize: 13.5))),
                            _customer(o),
                            _receiving(o),
                            _shippingFee(o),
                            _items(o),
                            _payment(o),
                            _invoiceCard(o),
                          ]),
                        ),
                      ),
            bottomNavigationBar: o == null ? null : _bottomBar(o),
          );
        },
      );
}

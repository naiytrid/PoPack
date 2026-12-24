import '../i18n.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import '../core.dart';
import 'home_shell.dart';

/// Checkout: choose how to receive the order, review the products and place the order.
/// Only the products ticked in the cart are ordered; the rest stay in the cart.
class CheckoutPage extends StatefulWidget {
  /// "Order Now" from a product page: order just these items, without touching the cart.
  /// When null, the products ticked in the cart are ordered.
  final List<CartItem>? direct;
  const CheckoutPage({super.key, this.direct});
  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  String method = 'pickup'; // 'pickup' | 'delivery'
  Map<String, dynamic>? profile;
  bool busy = false;

  List<CartItem> get _items => widget.direct ?? cart.selectedItems;
  int get _pcs => _items.fold<int>(0, (a, i) => a + i.qty);
  num get _total => _items.fold<num>(0, (a, i) => a + i.v.priceFor(i.qty) * i.qty);

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final p = await myProfile();
      if (mounted) setState(() => profile = p);
    } catch (_) {}
  }

  Future<void> _editAddress() async {
    final c = TextEditingController(text: profileAddress(profile));
    final value = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delivery address'.tr),
        content: TextField(
          controller: c,
          autofocus: true,
          minLines: 3,
          maxLines: 5,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(hintText: 'Street, number, RT/RW, village, district, city, province, postal code'.tr),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text('Cancel'.tr)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: brand),
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: Text('Save'.tr),
          ),
        ],
      ),
    );
    c.dispose();
    if (value == null || !mounted) return;
    try {
      await sb.rpc('update_my_address', params: {'new_address': value});
      await _loadProfile();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Failed: {e}'.trf({'e': e}));
    }
  }

  Future<void> _place() async {
    final sel = _items;
    if (sel.isEmpty) {
      toast(context, 'No products selected'.tr);
      return;
    }
    if (method == 'delivery' && !hasDeliveryAddress(profile)) {
      toast(context, 'Please add your delivery address first'.tr);
      return;
    }
    setState(() => busy = true);
    try {
      await sb.rpc('place_order', params: {
        'items': sel.map((i) => {'product_id': i.p.id, 'variant_id': i.v.id.isEmpty ? null : i.v.id, 'qty': i.qty}).toList(),
        'delivery': method,
        'address': method == 'delivery' ? profileAddress(profile) : null,
      });
      if (widget.direct == null) cart.removeMany(sel);
      if (mounted) {
        toast(context, 'Order submitted, waiting for admin approval'.tr);
        Navigator.of(context).popUntil((r) => r.isFirst);
        HomeShell.tab.value = 2; // History tab
      }
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // ---------- pieces ----------
  Widget _card(String title, Widget child, {Widget? trailing}) => Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        padding: const EdgeInsets.all(14),
        decoration: cardDeco(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
            if (trailing != null) trailing,
          ]),
          const SizedBox(height: 10),
          child,
        ]),
      );

  Widget _methodTile(String value, IconData icon, String title, String sub) {
    final on = method == value;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => method = value),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: on ? brand.withAlpha(14) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? brand : line, width: on ? 1.5 : 1),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(on ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: on ? brand : muted, size: 22),
          const SizedBox(width: 10),
          Icon(icon, color: on ? brand : muted, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              const SizedBox(height: 2),
              Text(sub, style: const TextStyle(color: muted, fontSize: 12.5, height: 1.35)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _methodCard() => _card(
        'Receiving method'.tr,
        Column(children: [
          _methodTile('pickup', Icons.store_mall_directory_outlined, 'Pickup at PT Compotec'.tr, 'Free. Collect your order at our location.'.tr),
          const SizedBox(height: 8),
          _methodTile('delivery', Icons.local_shipping_outlined, 'Delivery by company fleet'.tr, 'Shipping fee is added by our admin after reviewing your order.'.tr),
        ]),
      );

  Widget _addressCard() {
    if (method == 'pickup') {
      return _card(
        'Pickup location'.tr,
        const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.store_mall_directory_outlined, size: 20, color: navy),
          SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(companyName, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              SizedBox(height: 2),
              Text(companyAddress, style: TextStyle(color: muted, fontSize: 12.5, height: 1.4)),
            ]),
          ),
        ]),
      );
    }
    final ok = hasDeliveryAddress(profile);
    final name = '${profile?['full_name'] ?? ''}'.trim();
    final phone = '${profile?['phone'] ?? ''}'.trim();
    return _card(
      'Delivery address'.tr,
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(ok ? Icons.location_on_outlined : Icons.warning_amber_rounded, size: 20, color: ok ? navy : const Color(0xFFEA580C)),
        const SizedBox(width: 10),
        Expanded(
          child: ok
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (name.isNotEmpty || phone.isNotEmpty)
                    Text([name, phone].where((e) => e.isNotEmpty).join('  |  '), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  const SizedBox(height: 2),
                  Text(profileAddress(profile), style: const TextStyle(color: muted, fontSize: 12.5, height: 1.4)),
                ])
              : Text('You have not added a delivery address yet.'.tr, style: TextStyle(color: muted, fontSize: 13, height: 1.4)),
        ),
      ]),
      trailing: TextButton(
        onPressed: _editAddress,
        child: Text(ok ? 'Change'.tr : 'Add address'.tr, style: const TextStyle(color: brand, fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _productsCard(List<CartItem> items) => _card(
        'Products ({n})'.trf({'n': items.length}),
        Column(children: [
          for (var k = 0; k < items.length; k++) ...[
            if (k > 0) const Divider(height: 22, color: line),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 56,
                  height: 56,
                  color: const Color(0xFFF3F4F6),
                  child: (items[k].p.image == null || items[k].p.image!.isEmpty)
                      ? const Icon(Icons.inventory_2_outlined, color: Color(0xFF9CA3AF))
                      : Image.network(items[k].p.image!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Color(0xFF9CA3AF))),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(items[k].p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                  if (items[k].p.hasVariants)
                    Text('Type: {t}'.trf({'t': items[k].v.name}), style: const TextStyle(color: navy, fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('${nf(items[k].qty)} × ${rp(items[k].v.priceFor(items[k].qty))}', style: const TextStyle(color: muted, fontSize: 12.5)),
                ]),
              ),
              const SizedBox(width: 8),
              Text(rp(items[k].v.priceFor(items[k].qty) * items[k].qty), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            ]),
          ],
        ]),
      );

  Widget _notice() => Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0x1AF59E0B), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0x55F59E0B))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 18, color: Color(0xFFB45309)),
          SizedBox(width: 8),
          Expanded(child: Text(deliveryNotice.tr, style: TextStyle(color: Color(0xFF92400E), fontSize: 12.5, height: 1.4))),
        ]),
      );

  Widget _line(String l, String v, {Color? vc}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(l, style: const TextStyle(color: muted, fontSize: 13.5)),
          Text(v, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: vc)),
        ]),
      );

  Widget _summaryCard() => _card(
        'Order summary'.tr,
        Column(children: [
          _line('Products ({n} pcs)'.trf({'n': nf(_pcs)}), rp(_total)),
          _line('Shipping'.tr, method == 'delivery' ? 'Set by admin after review'.tr : 'Free (pickup)'.tr, vc: method == 'delivery' ? const Color(0xFFEA580C) : null),
          const Divider(height: 20, color: line),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(method == 'delivery' ? 'Subtotal'.tr : 'Total'.tr, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(rp(_total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: brand)),
          ]),
        ]),
      );

  Widget _bottomBar() => Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(24)), boxShadow: cardShadow),
        child: SafeArea(
          top: false,
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(method == 'delivery' ? 'Subtotal'.tr : 'Total'.tr, style: const TextStyle(color: muted, fontSize: 12.5)),
                Text(rp(_total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19, color: brand)),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: brand, minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                onPressed: (busy || _items.isEmpty || (method == 'delivery' && !hasDeliveryAddress(profile))) ? null : _place,
                child: busy
                    ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : FittedBox(fit: BoxFit.scaleDown, child: Text('Place Order'.tr, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
              ),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cart,
        builder: (_, __) {
          final items = _items;
          return Scaffold(
            appBar: AppBar(title: Text('Checkout'.tr)),
            body: items.isEmpty
                ? Center(child: Text('No products selected'.tr, style: TextStyle(color: muted)))
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
                        _methodCard(),
                        _addressCard(),
                        _productsCard(items),
                        _notice(),
                        _summaryCard(),
                        const SizedBox(height: 12),
                      ]),
                    ),
                  ),
            bottomNavigationBar: items.isEmpty ? null : _bottomBar(),
          );
        },
      );
}

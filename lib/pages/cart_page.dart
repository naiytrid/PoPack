import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import '../core.dart';
import '../fx.dart';
import 'auth_page.dart';
import 'edit_profile_page.dart';
import 'home_shell.dart';

class CartPage extends StatefulWidget {
  const CartPage({super.key});
  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  bool busy = false;
  String method = 'pickup'; // 'pickup' | 'delivery'
  Map<String, dynamic>? profile;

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
    await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => EditProfilePage(p: profile, isAdmin: false)));
    await _loadProfile();
  }

  /// Sends ONLY the checked products. Unchecked ones stay in the cart.
  Future<void> send() async {
    final sel = cart.selectedItems;
    if (sel.isEmpty) {
      toast(context, 'Select at least one product');
      return;
    }
    if (method == 'delivery' && !hasDeliveryAddress(profile)) {
      toast(context, 'Please add your delivery address first');
      await _editAddress();
      if (!hasDeliveryAddress(profile)) return;
    }
    final ok = await confirmAction(
      context,
      title: 'Submit this order?',
      message: '${sel.length} product(s) (${nf(cart.selectedPcs)} pcs) will be submitted. '
          '${method == 'delivery' ? 'Shipping fee will be added by our admin after review.' : 'You will pick the order up at PT Compotec.'}',
      confirmText: 'Submit',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    try {
      await sb.rpc('place_order', params: {
        'items': sel.map((i) => {'product_id': i.p.id, 'variant_id': i.v.id.isEmpty ? null : i.v.id, 'qty': i.qty}).toList(),
        'delivery': method,
        'address': method == 'delivery' ? profileAddress(profile) : null,
      });
      cart.removeMany(sel);
      if (mounted) {
        toast(context, 'Order submitted, waiting for admin approval');
        Navigator.of(context).popUntil((r) => r.isFirst);
        HomeShell.tab.value = 2; // History tab
      }
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _deleteSelected() async {
    final sel = cart.selectedItems;
    if (sel.isEmpty) return;
    final ok = await confirmAction(
      context,
      title: 'Remove ${sel.length} product(s)?',
      message: 'The selected products will be removed from your cart.',
      confirmText: 'Remove',
      danger: true,
    );
    if (ok) cart.removeMany(sel);
  }

  Future<void> _editQty(CartItem i) async {
    final c = TextEditingController(text: '${i.qty}');
    final n = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Change quantity'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(helperText: 'Minimum ${nf(i.v.minOrder)} pcs', suffixText: 'pcs'),
          onSubmitted: (_) => Navigator.pop(d, int.tryParse(c.text)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: brand),
              onPressed: () => Navigator.pop(d, int.tryParse(c.text)),
              child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (n != null) cart.setQty(i, n);
  }

  // ---------- delivery method + shipping notice ----------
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

  Widget _deliveryCard() {
    final addr = profileAddress(profile);
    final okAddr = hasDeliveryAddress(profile);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      padding: const EdgeInsets.all(14),
      decoration: cardDeco(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Receiving method', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 10),
        _methodTile('pickup', Icons.store_mall_directory_outlined, 'Pickup at PT Compotec', companyAddress),
        const SizedBox(height: 8),
        _methodTile('delivery', Icons.local_shipping_outlined, 'Delivery by company fleet', 'Shipping fee is added by our admin after reviewing your order.'),
        if (method == 'delivery') ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(okAddr ? Icons.location_on_outlined : Icons.warning_amber_rounded, size: 20, color: okAddr ? navy : const Color(0xFFEA580C)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(okAddr ? 'Deliver to' : 'No delivery address yet', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 2),
                  Text(okAddr ? addr : 'Add your address in your profile so we can calculate delivery.',
                      style: const TextStyle(color: muted, fontSize: 12.5, height: 1.35)),
                ]),
              ),
              TextButton(onPressed: _editAddress, child: Text(okAddr ? 'Change' : 'Add', style: const TextStyle(color: brand, fontWeight: FontWeight.w700))),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _shippingNotice() => Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0x1AF59E0B), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0x55F59E0B))),
        child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline, size: 18, color: Color(0xFFB45309)),
          SizedBox(width: 8),
          Expanded(child: Text(deliveryNotice, style: TextStyle(color: Color(0xFF92400E), fontSize: 12.5, height: 1.4))),
        ]),
      );

  String get _shipLine => method == 'delivery' ? 'Set by admin after review' : 'Free (pickup)';

  Widget _empty(IconData i, String t, {String? sub, String? btn, VoidCallback? onTap}) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: cardShadow),
              child: Icon(i, size: 52, color: brand)),
          const SizedBox(height: 16),
          Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub, style: const TextStyle(color: muted, fontSize: 13)),
          ],
          if (btn != null) ...[
            const SizedBox(height: 18),
            FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: brand, minimumSize: const Size(220, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                onPressed: onTap,
                child: Text(btn)),
          ],
        ]),
      );

  Widget _stepper(CartItem i) => Container(
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20), border: Border.all(color: line)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(visualDensity: VisualDensity.compact, iconSize: 18, icon: const Icon(Icons.remove), onPressed: i.qty > i.v.minOrder ? () => cart.dec(i) : null),
          InkWell(
            onTap: () => _editQty(i),
            child: SizedBox(
              width: 58,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
                  child: Text(nf(i.qty), key: ValueKey(i.qty), style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ),
          ),
          IconButton(visualDensity: VisualDensity.compact, iconSize: 18, icon: const Icon(Icons.add), onPressed: () => cart.inc(i)),
        ]),
      );

  Widget _check(bool value, VoidCallback onTap) => Checkbox(
        value: value,
        onChanged: (_) => onTap(),
        activeColor: brand,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      );

  Widget _item(CartItem i) => Dismissible(
        key: ValueKey(i.key),
        direction: DismissDirection.endToStart,
        onDismissed: (_) => cart.remove(i.key),
        background: Container(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(color: Colors.red.shade400, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.delete_outline, color: Colors.white)),
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          padding: const EdgeInsets.fromLTRB(4, 12, 12, 12),
          decoration: cardDeco(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(height: 82, child: Center(child: _check(i.selected, () => cart.toggle(i)))),
            const SizedBox(width: 2),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 82,
                height: 82,
                color: const Color(0xFFF3F4F6),
                child: (i.p.image == null || i.p.image!.isEmpty)
                    ? const Icon(Icons.inventory_2_outlined, color: Color(0xFF9CA3AF))
                    : Image.network(i.p.image!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Color(0xFF9CA3AF))),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(i.p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.3))),
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => cart.remove(i.key),
                    child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.close, size: 18, color: muted)),
                  ),
                ]),
                if (i.p.hasVariants)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('Type: ${i.v.name}', style: const TextStyle(color: navy, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(height: 2),
                Text('${rp(i.v.priceFor(i.qty))} / pcs  •  Min. ${nf(i.v.minOrder)}', style: const TextStyle(color: muted, fontSize: 12.5)),
                const SizedBox(height: 8),
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 6, children: [
                  _stepper(i),
                  Text(rp(i.v.priceFor(i.qty) * i.qty), style: const TextStyle(color: brand, fontWeight: FontWeight.w800, fontSize: 15)),
                ]),
              ]),
            ),
          ]),
        ),
      );

  /// Baris "Pilih semua" + tombol hapus yang dicentang
  Widget _selectBar() => Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        decoration: cardDeco(14),
        child: Row(children: [
          _check(cart.allSelected, () => cart.selectAll(!cart.allSelected)),
          const SizedBox(width: 4),
          Expanded(child: Text('Select all (${cart.count})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5))),
          if (cart.selectedCount > 0)
            TextButton.icon(
              onPressed: _deleteSelected,
              icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
              label: Text('Remove (${cart.selectedCount})', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
        ]),
      );

  Widget _sendBtn() => FilledButton(
        style: FilledButton.styleFrom(
            backgroundColor: brand, minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        onPressed: (busy || cart.selectedCount == 0) ? null : send,
        child: busy
            ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
            : Text(cart.selectedCount == 0 ? 'Select products first' : 'Submit Order (${cart.selectedCount})',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );

  Widget _row(String l, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(l, style: const TextStyle(color: muted, fontSize: 13.5)),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
        ]),
      );

  // Ringkasan untuk layar lebar (kartu di sisi kanan)
  Widget _summaryCard() => Container(
        padding: const EdgeInsets.all(18),
        decoration: cardDeco(14),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Order summary', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 14),
          _row('Selected products', '${cart.selectedCount} of ${cart.count}'),
          _row('Total quantity', '${nf(cart.selectedPcs)} pcs'),
          _row('Shipping', _shipLine),
          const Divider(height: 24, color: line),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('Subtotal', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(rp(cart.selectedTotal), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: brand)),
          ]),
          const SizedBox(height: 16),
          _sendBtn(),
          const SizedBox(height: 12),
          const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline, size: 15, color: muted),
            SizedBox(width: 6),
            Expanded(child: Text('Your order is reviewed by an admin first. The final total, including shipping, is shown on your order once approved.', style: TextStyle(color: muted, fontSize: 12, height: 1.4))),
          ]),
        ]),
      );

  // Bar bawah untuk HP
  Widget _bottomBar() => Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(24)), boxShadow: cardShadow),
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('Subtotal (${nf(cart.selectedPcs)} pcs)', style: const TextStyle(color: muted)),
              Text(rp(cart.selectedTotal), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: brand)),
            ]),
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              const Text('Shipping', style: TextStyle(color: muted, fontSize: 12.5)),
              Text(_shipLine, style: const TextStyle(color: muted, fontSize: 12.5)),
            ]),
            const SizedBox(height: 12),
            _sendBtn(),
          ]),
        ),
      );

  Widget _list() => ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
        _selectBar(),
        for (final i in cart.items.values) _item(i),
        _deliveryCard(),
        _shippingNotice(),
        const Padding(
            padding: EdgeInsets.all(12),
            child: Center(
                child: Text('Tick the products you want to order • swipe left to remove • tap the number to type a quantity',
                    style: TextStyle(color: muted, fontSize: 12), textAlign: TextAlign.center))),
      ]);

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: sb.auth.onAuthStateChange,
        builder: (_, __) {
          final logged = sb.auth.currentUser != null;
          return Scaffold(
            appBar: AppBar(title: const Text('Cart')),
            body: !logged
                ? _empty(Icons.lock_outline, 'Sign in to start ordering',
                    btn: 'Sign In / Sign Up', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthPage())))
                : ListenableBuilder(
                    listenable: cart,
                    builder: (_, __) {
                      if (cart.items.isEmpty) {
                        return _empty(Icons.shopping_basket_outlined, 'Your cart is empty',
                            sub: 'Add the packaging products you need',
                            btn: 'Browse Products',
                            onTap: () {
                              Navigator.of(context).popUntil((r) => r.isFirst);
                              HomeShell.tab.value = 1;
                            });
                      }
                      final wide = MediaQuery.sizeOf(context).width >= 860;
                      if (wide) {
                        return Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1100),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Expanded(child: _list()),
                              SizedBox(width: 340, child: Padding(padding: const EdgeInsets.fromLTRB(0, 14, 16, 0), child: _summaryCard())),
                            ]),
                          ),
                        );
                      }
                      return Column(children: [Expanded(child: _list()), _bottomBar()]);
                    },
                  ),
          );
        },
      );
}

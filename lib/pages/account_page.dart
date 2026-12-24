import '../i18n.dart';
import 'dart:async';
import '../skeleton.dart';
import 'package:flutter/material.dart';
import '../core.dart';
import 'auth_page.dart';
import 'edit_profile_page.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  late final StreamSubscription _sub;
  void _onSync() => mounted ? setState(() {}) : null; // auto reload
  @override
  void initState() {
    super.initState();
    _sub = sb.auth.onAuthStateChange.listen((_) => mounted ? setState(() {}) : null);
    sync.addListener(_onSync);
  }

  @override
  void dispose() {
    sync.removeListener(_onSync);
    _sub.cancel();
    super.dispose();
  }

  // Pesanan sekarang ada di tab Riwayat, jadi di sini hanya memuat profil
  Future<Map<String, dynamic>?> _load() => myProfile();

  Future<void> _edit(Map<String, dynamic>? p, bool isAdmin) async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => EditProfilePage(p: p, isAdmin: isAdmin)),
    );
    if (ok == true && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (sb.auth.currentUser == null) {
      return Scaffold(
        appBar: AppBar(title: Text('Account'.tr)),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: cardShadow),
                child: const Icon(Icons.person_outline, size: 52, color: brand)),
            const SizedBox(height: 16),
            Text('Not signed in'.tr, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: brand, minimumSize: const Size(220, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthPage())),
                child: Text('Sign In / Sign Up'.tr)),
            const SizedBox(height: 16),
            const LanguageCard(),
          ]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text('Account'.tr), centerTitle: false, automaticallyImplyLeading: false),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _load(),
        builder: (_, s) {
          if (s.hasError) return Center(child: Text('Failed to load: {e}'.trf({'e': s.error})));
          if (s.connectionState != ConnectionState.done) return const AccountSkeleton();
          final p = s.data;
          final isAdmin = p?['role'] == 'admin';
          final nama = _s(p?['full_name']);
          final email = sb.auth.currentUser!.email ?? '';
          final initial = (nama ?? (email.isEmpty ? '?' : email))[0].toUpperCase();
          final blocked = p?['status'] == 'rejected';
          final created = _s(p?['created_at']);
          final rows = <Widget>[
            if (_s(p?['company']) != null && !isAdmin) _infoRow(Icons.business_outlined, 'Company'.tr, _s(p?['company'])!),
            if (_s(p?['phone']) != null) _infoRow(Icons.phone_outlined, 'Phone'.tr, _s(p?['phone'])!),
            if (!isAdmin && profileAddress(p).isNotEmpty) _infoRow(Icons.location_on_outlined, 'Address'.tr, profileAddress(p)),
            if (created != null && created.length >= 10) _infoRow(Icons.event_outlined, 'Joined'.tr, created.substring(0, 10)),
          ];
          return RefreshIndicator(
            onRefresh: () async => setState(() {}),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                  // Kartu profil
                  Container(
                    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    padding: const EdgeInsets.all(20),
                    decoration: cardDeco(14),
                    child: Row(children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: const Color(0x1AE53935),
                        backgroundImage: _s(p?['avatar_url']) != null ? NetworkImage(_s(p?['avatar_url'])!) : null,
                        child: _s(p?['avatar_url']) != null
                            ? null
                            : Text(initial, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: brand)),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(nama ?? 'User'.tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ink)),
                          const SizedBox(height: 2),
                          Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 13)),
                          const SizedBox(height: 8),
                          isAdmin
                              ? _pill('Administrator'.tr, navy)
                              : (blocked ? _pill('Blocked'.tr, Colors.red) : _pill('Active account'.tr, const Color(0xFF16A34A))),
                        ]),
                      ),
                      IconButton(
                        tooltip: 'Edit profile'.tr,
                        icon: const Icon(Icons.edit_outlined, color: muted),
                        onPressed: () => _edit(p, isAdmin),
                      ),
                    ]),
                  ),
                  if (blocked)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)),
                      child: Text('Your account is blocked. Please contact an admin for more information.'.tr, style: TextStyle(fontSize: 13)),
                    ),
                  // Informasi akun
                  if (rows.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                      decoration: cardDeco(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Account information'.tr, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                        const SizedBox(height: 4),
                        for (var k = 0; k < rows.length; k++) ...[if (k > 0) const Divider(height: 1, color: line), rows[k]],
                      ]),
                    ),
                  // Pengaturan bahasa
                  const LanguageCard(),
                  // Tombol keluar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          foregroundColor: brand,
                          side: const BorderSide(color: brand),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: Text('Sign out?'.tr),
                            content: Text('You will need to sign in again to continue.'.tr),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel'.tr)),
                              TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Sign Out'.tr, style: TextStyle(color: Colors.red))),
                            ],
                          ),
                        );
                        if (ok == true) await sb.auth.signOut();
                      },
                      icon: const Icon(Icons.logout, size: 20),
                      label: Text('Sign Out'.tr, style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  String? _s(dynamic v) => (v is String && v.trim().isNotEmpty) ? v.trim() : null;

  Widget _pill(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: c.withAlpha(28), borderRadius: BorderRadius.circular(20)),
        child: Text(t, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w700)),
      );

  Widget _infoRow(IconData i, String l, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Icon(i, size: 19, color: muted),
          const SizedBox(width: 12),
          Text(l, style: const TextStyle(color: muted, fontSize: 13.5)),
          const SizedBox(width: 12),
          Expanded(child: Text(v, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
        ]),
      );
}
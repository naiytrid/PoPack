import 'i18n.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core.dart';

const _bucket = 'payment-proofs';

/// Pelanggan: pilih foto bukti, unggah, lalu kirim ke pesanan. true = berhasil.
Future<bool> uploadPaymentProof(BuildContext context, String orderId) async {
  XFile? f;
  try {
    f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80, maxWidth: 1600);
  } catch (e) {
    if (context.mounted) toast(context, 'Could not open the gallery: {e}'.trf({'e': e}));
    return false;
  }
  if (f == null) return false;

  String? path;
  try {
    final bytes = await f.readAsBytes();
    final name = f.name;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'jpg';
    final uid = sb.auth.currentUser!.id;
    path = '$uid/${orderId}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    await sb.storage.from(_bucket).uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: f.mimeType ?? 'image/${ext == 'jpg' ? 'jpeg' : ext}'),
        );
    await sb.rpc('submit_payment_proof', params: {'oid': orderId, 'proof_path': path});
    if (context.mounted) toast(context, 'Payment proof sent, waiting for admin confirmation'.tr);
    return true;
  } on StorageException catch (e) {
    if (context.mounted) toast(context, 'Upload failed: {e}'.trf({'e': e.message}));
  } on PostgrestException catch (e) {
    if (path != null) {
      try {
        await sb.storage.from(_bucket).remove([path]); // bersihkan file yatim
      } catch (_) {}
    }
    if (context.mounted) toast(context, e.message);
  } catch (e) {
    if (context.mounted) toast(context, 'Failed: {e}'.trf({'e': e}));
  }
  return false;
}

Future<String?> _signedUrl(BuildContext c, String path) async {
  try {
    return await sb.storage.from(_bucket).createSignedUrl(path, 600);
  } catch (e) {
    if (c.mounted) toast(c, 'Could not load the proof: {e}'.trf({'e': e}));
    return null;
  }
}

/// Admin & pelanggan: lihat foto bukti (bucket private, pakai signed URL).
Future<void> showProofDialog(BuildContext context, String path) async {
  final url = await _signedUrl(context, path);
  if (url == null || !context.mounted) return;
  await showDialog(
    context: context,
    builder: (d) => Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
            child: Row(children: [
              Expanded(child: Text('Payment proof'.tr, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(d)),
            ]),
          ),
          Flexible(
            child: InteractiveViewer(
              child: Image.network(
                url,
                fit: BoxFit.contain,
                loadingBuilder: (_, child, p) => p == null ? child : const SizedBox(height: 200, child: Center(child: CircularProgressIndicator())),
                errorBuilder: (_, __, ___) => SizedBox(height: 200, child: Center(child: Text('The image could not be loaded'.tr))),
              ),
            ),
          ),
        ]),
      ),
    ),
  );
}
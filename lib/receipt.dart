import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'core.dart';

// ====== Ubah data perusahaan di sini ======
const receiptCompany = 'PT Compotec International';
const receiptAddress = ''; // contoh: 'Jl. Contoh No. 1, Jakarta | 021-0000000'
// ==========================================

/// Bukti hanya untuk pesanan yang sudah disetujui admin.
bool canPrintReceipt(String status) => status == 'approved' || status == 'processing' || status == 'completed';

String _code(Map o) {
  final id = '${o['id']}';
  return (id.length >= 8 ? id.substring(0, 8) : id).toUpperCase();
}

String _two(int n) => n.toString().padLeft(2, '0');

String _date(dynamic v) {
  final d = v is DateTime ? v : DateTime.tryParse('$v')?.toLocal();
  if (d == null) return '-';
  return '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';
}

String _itemName(Map i) {
  final name = '${i['products']?['name'] ?? '-'}';
  final vn = i['variant_name'];
  return (vn is String && vn.isNotEmpty && vn != name) ? '$name - $vn' : name;
}

/// Tanggal disetujui admin (dari log status), kalau ada.
String _approvedAt(Map o) {
  final log = [for (final e in ((o['order_status_log'] as List?) ?? const [])) Map<String, dynamic>.from(e as Map)]
    ..sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
  for (final e in log) {
    if (e['status'] == 'approved') return _date(e['created_at']);
  }
  return '-';
}

Future<Uint8List> buildReceipt(Map o) async {
  final profile = await myProfile();
  final email = sb.auth.currentUser?.email ?? '-';
  String v(dynamic x) => (x is String && x.trim().isNotEmpty) ? x.trim() : '-';

  pw.MemoryImage? logo;
  try {
    final d = await rootBundle.load('assets/images/logo.png');
    logo = pw.MemoryImage(d.buffer.asUint8List());
  } catch (_) {}

  final items = (o['order_items'] as List).cast<Map>();
  num total = 0;
  for (final i in items) {
    total += (i['qty'] as num) * (i['price'] as num);
  }
  final pcs = items.fold<num>(0, (a, i) => a + (i['qty'] as num));

  const red = PdfColor.fromInt(0xFFE53935);
  const grey = PdfColors.grey700;
  final base = pw.TextStyle(fontSize: 10);
  final bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
  final small = pw.TextStyle(fontSize: 9, color: grey);

  pw.Widget kv(String k, String val) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 78, child: pw.Text(k, style: small)),
          pw.Expanded(child: pw.Text(val, style: base)),
        ]),
      );

  pw.Widget cell(String t, {pw.TextAlign align = pw.TextAlign.left, bool head = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: pw.Text(t, textAlign: align, style: head ? bold : base),
      );

  final doc = pw.Document(title: 'Bukti Pesanan ${_code(o)}', author: receiptCompany);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Halaman ${c.pageNumber} dari ${c.pagesCount}', style: small),
      ),
      build: (c) => [
        // ---- kepala ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          if (logo != null) pw.Container(width: 42, height: 42, child: pw.Image(logo)),
          if (logo != null) pw.SizedBox(width: 10),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('PoPack', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.Text(receiptCompany, style: small),
              if (receiptAddress.isNotEmpty) pw.Text(receiptAddress, style: small),
            ]),
          ),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('BUKTI PESANAN', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: red)),
            pw.Text('No. #${_code(o)}', style: bold),
          ]),
        ]),
        pw.SizedBox(height: 10),
        pw.Container(height: 2, color: red),
        pw.SizedBox(height: 14),

        // ---- info pembeli & pesanan ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('PEMBELI', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey)),
              pw.SizedBox(height: 6),
              kv('Nama', v(profile?['full_name'])),
              kv('Perusahaan', v(profile?['company'])),
              kv('No. HP', v(profile?['phone'])),
              kv('Email', email),
            ]),
          ),
          pw.SizedBox(width: 20),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('PESANAN', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey)),
              pw.SizedBox(height: 6),
              kv('Tanggal pesan', _date(o['created_at'])),
              kv('Disetujui', _approvedAt(o)),
              kv('Status', statusLabel['${o['status']}'] ?? '${o['status']}'),
              kv('Jumlah', '${nf(pcs)} pcs (${items.length} produk)'),
            ]),
          ),
        ]),
        pw.SizedBox(height: 18),

        // ---- tabel produk ----
        pw.Table(
          border: const pw.TableBorder(
            horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
            bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.8),
          ),
          columnWidths: const {
            0: pw.FixedColumnWidth(26),
            1: pw.FlexColumnWidth(4),
            2: pw.FixedColumnWidth(56),
            3: pw.FlexColumnWidth(2.2),
            4: pw.FlexColumnWidth(2.4),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                cell('No', head: true),
                cell('Produk', head: true),
                cell('Qty', align: pw.TextAlign.right, head: true),
                cell('Harga / pcs', align: pw.TextAlign.right, head: true),
                cell('Subtotal', align: pw.TextAlign.right, head: true),
              ],
            ),
            for (var k = 0; k < items.length; k++)
              pw.TableRow(children: [
                cell('${k + 1}'),
                cell(_itemName(items[k])),
                cell(nf(items[k]['qty'] as num), align: pw.TextAlign.right),
                cell(rp(items[k]['price'] as num), align: pw.TextAlign.right),
                cell(rp((items[k]['qty'] as num) * (items[k]['price'] as num)), align: pw.TextAlign.right),
              ]),
          ],
        ),
        pw.SizedBox(height: 12),

        // ---- total ----
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            width: 230,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(color: PdfColors.grey100, borderRadius: pw.BorderRadius.circular(6)),
            child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('TOTAL', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
              pw.Text(rp(total), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: red)),
            ]),
          ),
        ),
        pw.SizedBox(height: 28),

        // ---- catatan ----
        pw.Text('Catatan', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey)),
        pw.SizedBox(height: 3),
        pw.Text(
          'Dokumen ini adalah bukti pesanan yang disetujui dan dibuat otomatis oleh sistem PoPack. '
          'Dokumen ini bukan merupakan bukti pembayaran.',
          style: small,
        ),
        pw.SizedBox(height: 3),
        pw.Text('Dicetak pada ${_date(DateTime.now())}', style: small),
      ],
    ),
  );
  return doc.save();
}

/// Unduh sebagai PDF (web: langsung terunduh, HP: muncul menu simpan / bagikan).
Future<void> downloadReceipt(BuildContext context, Map o) async {
  try {
    final bytes = await buildReceipt(o);
    await Printing.sharePdf(bytes: bytes, filename: 'Bukti-Pesanan-${_code(o)}.pdf');
  } catch (e) {
    if (context.mounted) toast(context, 'Gagal membuat bukti: $e');
  }
}

/// Buka dialog cetak (printer / simpan sebagai PDF).
Future<void> printReceipt(BuildContext context, Map o) async {
  try {
    final bytes = await buildReceipt(o);
    await Printing.layoutPdf(name: 'Bukti-Pesanan-${_code(o)}', onLayout: (_) async => bytes);
  } catch (e) {
    if (context.mounted) toast(context, 'Gagal mencetak: $e');
  }
}
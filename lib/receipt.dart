import 'i18n.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'config.dart';
import 'core.dart';

const receiptCompany = companyName;
const receiptAddress = companyAddress; // edit in config.dart

/// Only for orders already approved by the admin.
bool canPrintReceipt(String status) => status == 'approved' || status == 'processing' || status == 'completed';

String _code(Map o) => orderCode(o);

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

/// Date approved by the admin (from the status log), if any.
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
  final productsTotal = itemsTotal(o);
  final shipping = shippingFeeOf(o) ?? 0;
  final total = productsTotal + shipping;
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

  final doc = pw.Document(title: 'Order Receipt {c}'.trf({'c': _code(o)}), author: receiptCompany);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page {a} of {b}'.trf({'a': c.pageNumber, 'b': c.pagesCount}), style: small),
      ),
      build: (c) => [
        // ---- header ----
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
            pw.Text('ORDER RECEIPT'.tr, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: red)),
            pw.Text('No. #${_code(o)}', style: bold),
          ]),
        ]),
        pw.SizedBox(height: 10),
        pw.Container(height: 2, color: red),
        pw.SizedBox(height: 14),

        // ---- customer & order info ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('CUSTOMER'.tr, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey)),
              pw.SizedBox(height: 6),
              kv('Name'.tr, v(profile?['full_name'])),
              kv('Company'.tr, v(profile?['company'])),
              kv('Phone'.tr, v(profile?['phone'])),
              kv('Email'.tr, email),
            ]),
          ),
          pw.SizedBox(width: 20),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('ORDER'.tr, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey)),
              pw.SizedBox(height: 6),
              kv('Order date'.tr, _date(o['created_at'])),
              kv('Approved'.tr, _approvedAt(o)),
              kv('Status'.tr, statusLabel['${o['status']}'] ?? '${o['status']}'),
              kv('Quantity'.tr, '{n} pcs ({p} product(s))'.trf({'n': nf(pcs), 'p': items.length})),
              kv('Receiving'.tr, deliveryLabel(o)),
            ]),
          ),
        ]),
        pw.SizedBox(height: 18),

        // ---- product table ----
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
                cell('No'.tr, head: true),
                cell('Product'.tr, head: true),
                cell('Qty'.tr, align: pw.TextAlign.right, head: true),
                cell('Price / pcs'.tr, align: pw.TextAlign.right, head: true),
                cell('Subtotal'.tr, align: pw.TextAlign.right, head: true),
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
            child: pw.Column(children: [
              pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                pw.Text('Products'.tr, style: base),
                pw.Text(rp(productsTotal), style: base),
              ]),
              pw.SizedBox(height: 4),
              pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                pw.Text('Shipping'.tr, style: base),
                pw.Text(isDelivery(o) ? rp(shipping) : 'Free (pickup)'.tr, style: base),
              ]),
              pw.Divider(color: PdfColors.grey400, thickness: 0.5),
              pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                pw.Text('TOTAL'.tr, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                pw.Text(rp(total), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: red)),
              ]),
            ]),
          ),
        ),
        pw.SizedBox(height: 28),

        // ---- notes ----
        pw.Text('Notes'.tr, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey)),
        pw.SizedBox(height: 3),
        pw.Text(
          'This document is the proof of an approved order, generated automatically by the PoPack system. It is not a proof of payment.'.tr,
          style: small,
        ),
        pw.SizedBox(height: 3),
        pw.Text('Printed on {d}'.trf({'d': _date(DateTime.now())}), style: small),
      ],
    ),
  );
  return doc.save();
}

/// Download as PDF (web: downloads directly, mobile: save / share sheet).
Future<void> downloadReceipt(BuildContext context, Map o) async {
  try {
    final bytes = await buildReceipt(o);
    await Printing.sharePdf(bytes: bytes, filename: 'Order-Receipt-${_code(o)}.pdf');
  } catch (e) {
    if (context.mounted) toast(context, 'Could not create the receipt: {e}'.trf({'e': e}));
  }
}

/// Open the print dialog (printer / save as PDF).
Future<void> printReceipt(BuildContext context, Map o) async {
  try {
    final bytes = await buildReceipt(o);
    await Printing.layoutPdf(name: 'Order-Receipt-${_code(o)}', onLayout: (_) async => bytes);
  } catch (e) {
    if (context.mounted) toast(context, 'Could not print: {e}'.trf({'e': e}));
  }
}
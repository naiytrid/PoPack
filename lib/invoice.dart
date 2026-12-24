import 'i18n.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'config.dart';
import 'core.dart';

// ---------------------------------------------------------------------
// Invoice (PDF). Layout follows the sample invoice, without the letterhead.
// Settings (invoice code, due days, bank account, signer) live in config.dart.
// ---------------------------------------------------------------------

/// An invoice is available once the admin has approved the order (shipping fee is final by then).
bool canInvoice(String status) => status == 'approved' || status == 'processing' || status == 'completed';

const _invoiceSelect = 'id,status,created_at,delivery_method,ship_address,distance_km,shipping_fee,invoice_seq,payment_status,'
    'profiles(full_name,company,phone,address),'
    'order_items(qty,price,variant_name,products(name)),'
    'order_status_log(status,note,created_at)';

Future<Map<String, dynamic>> fetchInvoiceOrder(String id) async =>
    Map<String, dynamic>.from(await sb.from('orders').select(_invoiceSelect).eq('id', id).single());

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _roman = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X', 'XI', 'XII'];

String _dmy(DateTime d) => '${d.day} ${_months[d.month - 1]}, ${d.year}';

/// Invoice date = the day the admin approved the order (falls back to the order date).
DateTime _invoiceDate(Map o) {
  final log = [for (final e in ((o['order_status_log'] as List?) ?? const [])) Map<String, dynamic>.from(e as Map)]
    ..sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
  for (final e in log) {
    if (e['status'] == 'approved') {
      final d = DateTime.tryParse('${e['created_at']}')?.toLocal();
      if (d != null) return d;
    }
  }
  return DateTime.tryParse('${o['created_at']}')?.toLocal() ?? DateTime.now();
}

/// e.g. INV/CPI/XII/26-0065
String invoiceNumber(Map o) {
  final d = _invoiceDate(o);
  final seq = ((o['invoice_seq'] as num?) ?? 0).toInt();
  final yy = (d.year % 100).toString().padLeft(2, '0');
  return 'INV/$invoiceCode/${_roman[d.month - 1]}/$yy-${seq.toString().padLeft(4, '0')}';
}

String _rp(num n) => 'Rp ${nfId(n)}';

Future<Uint8List> buildInvoice(Map o) async {
  final who = (o['profiles'] as Map?) ?? const {};
  String v(dynamic x) => (x is String && x.trim().isNotEmpty) ? x.trim() : '-';

  final company = '${who['company'] ?? ''}'.trim();
  final person = '${o['ship_name'] ?? who['full_name'] ?? ''}'.trim();
  final billName = company.isNotEmpty && person.isNotEmpty ? '$company ( $person )' : (company.isNotEmpty ? company : v(person));
  final shipAddr = '${o['ship_address'] ?? ''}'.trim();
  final billAddr = shipAddr.isNotEmpty ? shipAddr : profileAddress(who);

  final items = (o['order_items'] as List).cast<Map>();
  final sub = itemsTotal(o);
  final ship = shippingFeeOf(o) ?? 0;
  final balance = sub + ship;

  final date = _invoiceDate(o);
  final due = date.add(const Duration(days: invoiceDueDays));

  const navyC = PdfColor.fromInt(0xFF1F3A5F);
  const grey = PdfColor.fromInt(0xFF555B66);
  const border = PdfColor.fromInt(0xFFB8BCC4);
  const base = pw.TextStyle(fontSize: 9.5, color: PdfColors.grey900);
  const bold = pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.grey900);
  const label = pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: navyC);
  const head = pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: grey);

  pw.Widget meta(String k, String val) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 5),
        child: pw.Row(mainAxisSize: pw.MainAxisSize.min, crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 96, child: pw.Text(k, textAlign: pw.TextAlign.right, style: label)),
          pw.SizedBox(width: 8),
          pw.SizedBox(width: 130, child: pw.Text(val, style: base)),
        ]),
      );

  pw.Widget cell(String t, {pw.TextAlign align = pw.TextAlign.left, pw.TextStyle? style}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: pw.Text(t, textAlign: align, style: style ?? base),
      );

  pw.Widget total(String k, String val, {bool strong = false, bool line = false}) => pw.Container(
        width: 240,
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        decoration: line ? const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: PdfColors.grey800, width: 0.8))) : null,
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text(k, style: pw.TextStyle(fontSize: strong ? 11 : 9.5, fontWeight: pw.FontWeight.bold, color: navyC)),
          pw.Text(val, style: pw.TextStyle(fontSize: strong ? 11 : 9.5, fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal)),
        ]),
      );

  pw.Widget pay(String k, String val) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 90, child: pw.Text(k, style: const pw.TextStyle(fontSize: 9, color: grey))),
          pw.Text(': ', style: base),
          pw.Expanded(child: pw.Text(val, style: base)),
        ]),
      );

  final phoneTxt = '${o['ship_phone'] ?? who['phone'] ?? ''}'.trim();
  final rows = math.max(9, items.length);
  final receiving = isDelivery(o)
      ? 'Delivery by company fleet${o['distance_km'] != null ? ' (est. ${((o['distance_km'] as num) * 10).round() / 10} km)' : ''}'
      : 'Pickup at $companyName';

  final doc = pw.Document(title: 'Invoice ${invoiceNumber(o)}', author: companyName);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(40, 44, 40, 40),
      build: (c) => [
        // ---- title (no letterhead) ----
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('INVOICE', style: const pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: grey, decoration: pw.TextDecoration.underline)),
        ),
        pw.SizedBox(height: 22),

        // ---- bill to + meta ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Container(
                width: 190,
                padding: const pw.EdgeInsets.only(bottom: 3),
                decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: border, width: 0.8))),
                child: pw.Text('BILL TO', style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: navyC)),
              ),
              pw.SizedBox(height: 8),
              pw.Text(billName, style: base),
              pw.SizedBox(height: 8),
              pw.SizedBox(width: 230, child: pw.Text(billAddr.isEmpty ? '-' : billAddr, style: base)),
              if (phoneTxt.isNotEmpty) ...[
                pw.SizedBox(height: 4),
                pw.Text('Phone: $phoneTxt', style: base),
              ],
            ]),
          ),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            meta('Invoice No:', invoiceNumber(o)),
            meta('Invoice Date:', _dmy(date)),
            meta('Due Date:', _dmy(due)),
            meta('Purchase Order No:', '-'),
          ]),
        ]),
        pw.SizedBox(height: 22),

        // ---- items ----
        pw.Table(
          border: pw.TableBorder.all(color: border, width: 0.6),
          columnWidths: const {
            0: pw.FlexColumnWidth(4.2),
            1: pw.FixedColumnWidth(62),
            2: pw.FixedColumnWidth(46),
            3: pw.FixedColumnWidth(84),
            4: pw.FixedColumnWidth(96),
          },
          children: [
            pw.TableRow(children: [
              cell('DESCRIPTION', align: pw.TextAlign.center, style: head),
              cell('QTY', align: pw.TextAlign.center, style: head),
              cell('UOM', align: pw.TextAlign.center, style: head),
              cell('UNIT PRICE', align: pw.TextAlign.center, style: head),
              cell('TOTAL', align: pw.TextAlign.center, style: head),
            ]),
            for (var k = 0; k < rows; k++)
              pw.TableRow(
                decoration: pw.BoxDecoration(color: k.isEven ? PdfColors.grey200 : PdfColors.white),
                children: k < items.length
                    ? [
                        cell(_itemName(items[k])),
                        cell(nfId(items[k]['qty'] as num), align: pw.TextAlign.right),
                        cell('Pcs', align: pw.TextAlign.center),
                        cell(_rp(items[k]['price'] as num), align: pw.TextAlign.right),
                        cell(_rp((items[k]['qty'] as num) * (items[k]['price'] as num)), align: pw.TextAlign.right),
                      ]
                    : [cell(' '), cell(' '), cell(' '), cell(' '), cell(' ')],
              ),
          ],
        ),
        pw.SizedBox(height: 10),

        // ---- notes (left) + totals (right) ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.only(top: 22, right: 20),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('Based On Order #${orderCode(o)}', style: base),
                pw.SizedBox(height: 4),
                pw.Text('Receiving method: $receiving', style: base),
              ]),
            ),
          ),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            total('Subtotal', _rp(sub)),
            total('Discount', 'Rp -'),
            total('Subtotal Less Discount', _rp(sub)),
            total('Shipping Fee', isDelivery(o) ? _rp(ship) : 'Rp -', line: true),
            pw.SizedBox(height: 6),
            total('Balance Due', _rp(balance), strong: true),
          ]),
        ]),
        pw.SizedBox(height: 30),

        // ---- payment + signature ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Container(
                width: 120,
                padding: const pw.EdgeInsets.only(bottom: 2),
                decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey800, width: 0.8))),
                child: pw.Text('Payment Instructions', style: bold),
              ),
              pw.SizedBox(height: 4),
              pw.Text('Please make the payment via bank transfer to the following account:', style: const pw.TextStyle(fontSize: 9, color: grey)),
              pw.SizedBox(height: 6),
              pay('Beneficiary Name', v(bankBeneficiary)),
              pay('Bank Name', v(bankName)),
              pay('Account Number', v(bankAccountNo)),
              pw.SizedBox(height: 4),
              pw.Text('Amount to transfer: ${_rp(balance)}', style: bold),
            ]),
          ),
          pw.SizedBox(width: 20),
          pw.SizedBox(
            width: 170,
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('Your Faithfully', style: base),
              pw.SizedBox(height: 64),
              if (invoiceSignerName.isNotEmpty)
                pw.Text(invoiceSignerName, style: const pw.TextStyle(fontSize: 9.5, decoration: pw.TextDecoration.underline))
              else
                pw.Container(width: 140, height: 0.8, color: PdfColors.grey800),
              if (invoiceSignerTitle.isNotEmpty) pw.Text(invoiceSignerTitle, style: base),
            ]),
          ),
        ]),
      ],
    ),
  );
  return doc.save();
}

String _itemName(Map i) {
  final name = '${i['products']?['name'] ?? '-'}';
  final vn = i['variant_name'];
  return (vn is String && vn.isNotEmpty && vn != name) ? '$name - $vn' : name;
}

String _file(Map o) => 'Invoice-${invoiceNumber(o).replaceAll('/', '-')}';

/// Download as PDF (web: downloads directly, mobile: share / save sheet).
Future<void> downloadInvoice(BuildContext context, String orderId) async {
  try {
    final o = await fetchInvoiceOrder(orderId);
    final bytes = await buildInvoice(o);
    await Printing.sharePdf(bytes: bytes, filename: '${_file(o)}.pdf');
  } catch (e) {
    if (context.mounted) toast(context, 'Could not create the invoice: {e}'.trf({'e': e}));
  }
}

/// Open the print dialog (printer or "save as PDF").
Future<void> printInvoice(BuildContext context, String orderId) async {
  try {
    final o = await fetchInvoiceOrder(orderId);
    final bytes = await buildInvoice(o);
    await Printing.layoutPdf(name: _file(o), onLayout: (_) async => bytes);
  } catch (e) {
    if (context.mounted) toast(context, 'Could not print the invoice: {e}'.trf({'e': e}));
  }
}

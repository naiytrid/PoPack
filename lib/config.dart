// ======================================================================
// Business settings. Edit the values here, nothing else needs to change.
// ======================================================================

const companyName = 'PT Compotec International';

/// Pickup / dispatch point. Distances for delivery are measured from here.
const companyAddress = 'Jl. Neglasari 2 No. 6, Kedung Halang, Bogor 16710, Jawa Barat, Indonesia';

/// Approximate coordinates of the address above (Kedung Halang, Bogor).
/// Only used for the distance ESTIMATE shown to the admin. For a more precise
/// start point, replace with the exact latitude/longitude from Google Maps.
const companyLat = -6.552222;
const companyLng = 106.808333;

// ---------------- Invoice ----------------
/// Invoice number format: INV/<code>/<roman month>/<yy>-<sequence>
const invoiceCode = 'CPI';

/// Payment due date = invoice date + this many days.
const invoiceDueDays = 30;

/// Payment instructions printed on the invoice.
/// TODO: bank account details have not been provided yet. Fill these in.
const bankBeneficiary = 'PT Compotec International';
const bankName = ''; // e.g. 'BCA (IDR)'
const bankAccountNo = ''; // e.g. '1234567890'

/// Printed under "Your Faithfully" on the invoice. Leave empty for a blank signature line.
const invoiceSignerName = '';
const invoiceSignerTitle = '';

// ---------------- Delivery ----------------
const deliveryNotice = 'Prices do not include shipping. For delivery orders, our admin will add the '
    'shipping fee after reviewing your order. The final total (products + shipping) is the amount you pay.';

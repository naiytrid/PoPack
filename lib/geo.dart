import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'config.dart';

/// Distance estimation for delivery orders.
/// Uses OpenStreetMap services (no API key needed):
///  - Nominatim: address -> coordinates
///  - OSRM:      coordinates -> driving distance
/// The result is only an ESTIMATE to help the admin decide the shipping fee.

class GeoPoint {
  final double lat, lng;
  const GeoPoint(this.lat, this.lng);
}

const _companyPoint = GeoPoint(companyLat, companyLng);

Map<String, String> get _headers => {
      'Accept': 'application/json',
      if (!kIsWeb) 'User-Agent': 'PoPack-OrderApp/1.0 (PT Compotec International)',
    };

Future<GeoPoint?> geocode(String query) async {
  try {
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'format': 'jsonv2',
      'limit': '1',
      'countrycodes': 'id',
      'q': query,
    });
    final r = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) return null;
    final list = jsonDecode(r.body);
    if (list is! List || list.isEmpty) return null;
    final lat = double.tryParse('${list.first['lat']}');
    final lng = double.tryParse('${list.first['lon']}');
    if (lat == null || lng == null) return null;
    return GeoPoint(lat, lng);
  } catch (_) {
    return null;
  }
}

/// Tries the full address first, then less specific versions of it.
Future<GeoPoint?> geocodeAddress({
  String line = '',
  String village = '',
  String district = '',
  String city = '',
  String province = '',
  String postal = '',
}) async {
  List<String> clean(List<String> l) => l.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  final tries = <String>{
    clean([line, village, district, city, province, postal]).join(', '),
    clean([village, district, city, province]).join(', '),
    clean([district, city, province]).join(', '),
    clean([city, province]).join(', '),
  }.where((q) => q.isNotEmpty).toList();
  for (var i = 0; i < tries.length; i++) {
    final g = await geocode(tries[i]);
    if (g != null) return g;
    if (i < tries.length - 1) await Future.delayed(const Duration(milliseconds: 1100)); // Nominatim: max 1 request/second
  }
  return null;
}

double _haversineKm(GeoPoint a, GeoPoint b) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.lat - a.lat), dLng = rad(b.lng - a.lng);
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(h.toDouble()));
}

/// Driving distance in km. Falls back to straight-line x 1.3 if routing is unavailable.
Future<double> drivingKm(GeoPoint from, GeoPoint to) async {
  try {
    final uri = Uri.parse('https://router.project-osrm.org/route/v1/driving/'
        '${from.lng},${from.lat};${to.lng},${to.lat}?overview=false');
    final r = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 10));
    if (r.statusCode == 200) {
      final j = jsonDecode(r.body);
      final m = (j['routes'] as List?)?.first?['distance'];
      if (m is num) return m / 1000;
    }
  } catch (_) {}
  return _haversineKm(from, to) * 1.3;
}

double _round1(double v) => (v * 10).round() / 10;

/// Estimated distance (km) from PT Compotec to a free-text address.
/// Returns null if the address cannot be located.
Future<double?> estimateDistanceFromAddress(String address) async {
  final q = address.trim();
  if (q.isEmpty) return null;
  // Try the full text, then progressively shorter versions (drop leading parts such as street / RT / RW).
  final parts = q.split(RegExp(r'[,\n]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  final tries = <String>{
    for (var i = 0; i < parts.length && i < 4; i++) parts.sublist(i).join(', '),
  }.toList();
  GeoPoint? dest;
  for (var i = 0; i < tries.length && dest == null; i++) {
    dest = await geocode(tries[i]);
    if (dest == null && i < tries.length - 1) await Future.delayed(const Duration(milliseconds: 1100));
  }
  if (dest == null) return null;
  return _round1(await drivingKm(_companyPoint, dest));
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// Chrome: http://127.0.0.1:8000
// Android emulator: http://10.0.2.2:8000
// Real phone: your PC's Wi-Fi IP, e.g. http://192.168.1.5:8000
const baseUrl = 'http://127.0.0.1:8000';

// Login token, kept in memory for now (lost when the app restarts).
String? authToken;
String userRole = 'passenger';

Map<String, String> authHeaders() => {
  'Content-Type': 'application/json',
  if (authToken != null) 'Authorization': 'Bearer $authToken',
};

String errorText(http.Response res) {
  try {
    final b = jsonDecode(res.body);
    if (b is Map && b['detail'] != null) return b['detail'].toString();
  } catch (_) {}
  return 'Error ${res.statusCode}';
}

String formatDeparture(dynamic iso) {
  if (iso == null) return '';
  final t = DateTime.parse('$iso').toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  final ampm = t.hour >= 12 ? 'PM' : 'AM';
  return '${months[t.month - 1]} ${t.day}, $h:$m $ampm';
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  authToken = prefs.getString('token');
  userRole = prefs.getString('role') ?? 'passenger';
  runApp(CarpoolApp(loggedIn: authToken != null));
}

class CarpoolApp extends StatelessWidget {
  final bool loggedIn;
  const CarpoolApp({super.key, required this.loggedIn});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Carpool',
      theme: ThemeData(colorSchemeSeed: Colors.green, useMaterial3: true),
      home: loggedIn ? const ListingsScreen() : const LoginScreen(),
    );
  }
}

// ---------------------------------------------------------------- LOGIN

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final phone = TextEditingController();
  final code = TextEditingController();
  final name = TextEditingController();
  String role = 'passenger';
  bool codeSent = false;
  bool loading = false;
  String? error;

  Future<void> requestOtp() async {
    if (name.text.trim().isEmpty || phone.text.trim().isEmpty) {
      setState(() => error = 'Enter your full name and phone number');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/auth/request-otp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'phone': phone.text.trim()}),
      );
      if (res.statusCode == 200) {
        setState(() => codeSent = true);
      } else {
        setState(() => error = errorText(res));
      }
    } catch (e) {
      setState(() => error = 'Could not reach the server');
    }
    if (mounted) setState(() => loading = false);
  }

  String? extractToken(dynamic body) {
    if (body is String) return body;
    if (body is Map) {
      return (body['access_token'] ?? body['token'])?.toString();
    }
    return null;
  }

  Future<void> verifyOtp() async {
    if (code.text.trim().isEmpty) {
      setState(() => error = 'Enter the code');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/auth/verify-otp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'phone': phone.text.trim(),
          'code': code.text.trim(),
          'full_name': name.text.trim(),
          'role': role,
        }),
      );
      if (res.statusCode == 200) {
        final token = extractToken(jsonDecode(res.body));
        if (token == null) {
          setState(() => error = 'Logged in, but no token found: ${res.body}');
        } else {
          authToken = token;
          userRole = role;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('token', token);
          await prefs.setString('role', role);
          if (!mounted) return;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const ListingsScreen()),
          );
          return;
        }
      } else {
        setState(() => error = errorText(res));
      }
    } catch (e) {
      setState(() => error = 'Could not reach the server');
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Carpool')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              const Text(
                'Sign in',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: name,
                enabled: !codeSent,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Full name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phone,
                enabled: !codeSent,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'passenger', label: Text('Passenger')),
                  ButtonSegment(value: 'driver', label: Text('Driver')),
                ],
                selected: {role},
                onSelectionChanged: codeSent
                    ? null
                    : (s) => setState(() => role = s.first),
              ),
              if (codeSent) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: code,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Code (check the uvicorn terminal)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: loading ? null : (codeSent ? verifyOtp : requestOtp),
                child: loading
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(codeSent ? 'Verify and sign in' : 'Send code'),
              ),
              if (codeSent)
                TextButton(
                  onPressed: loading
                      ? null
                      : () => setState(() {
                          codeSent = false;
                          code.clear();
                          error = null;
                        }),
                  child: const Text('Change name or number'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------- PAYMENT

Future<void> payForBooking(BuildContext context, int bookingId) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final init = await http.post(
      Uri.parse('$baseUrl/payments/initialize'),
      headers: authHeaders(),
      body: jsonEncode({'booking_id': bookingId}),
    );
    if (init.statusCode != 200) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(init))));
      return;
    }
    final data = jsonDecode(init.body) as Map<String, dynamic>;
    final reference = data['reference'] as String;
    final url = data['authorization_url'] as String;

    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!context.mounted) return;

    final paid = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: const Text('Complete payment'),
        content: const Text(
          'Pay on the Paystack page that opened, then come back here and '
          'tap "I\'ve paid". Your seat is held for 10 minutes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('I\'ve paid'),
          ),
        ],
      ),
    );
    if (paid != true) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Payment not completed. Your seat is held briefly.'),
        ),
      );
      return;
    }

    final ver = await http.get(
      Uri.parse('$baseUrl/payments/verify/$reference'),
      headers: authHeaders(),
    );
    if (ver.statusCode != 200) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(ver))));
      return;
    }
    final result = jsonDecode(ver.body) as Map<String, dynamic>;
    if (result['booking_status'] == 'confirmed') {
      messenger.showSnackBar(
        const SnackBar(content: Text('Booking confirmed. Safe trip!')),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Not confirmed yet (payment: ${result['payment_status']}, '
            'booking: ${result['booking_status']}).',
          ),
        ),
      );
    }
  } catch (e) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Something went wrong with payment')),
    );
  }
}

// -------------------------------------------------------------- LISTINGS

class ListingsScreen extends StatefulWidget {
  const ListingsScreen({super.key});

  @override
  State<ListingsScreen> createState() => _ListingsScreenState();
}

class _ListingsScreenState extends State<ListingsScreen> {
  late Future<List<dynamic>> listings = fetchListings();

  Future<List<dynamic>> fetchListings() async {
    final res = await http.get(Uri.parse('$baseUrl/listings'));
    if (res.statusCode != 200) throw Exception('Error ${res.statusCode}');
    return jsonDecode(res.body) as List<dynamic>;
  }

  Future<void> refresh() async {
    setState(() {
      listings = fetchListings();
    });
    await listings;
  }

  Future<void> book(int listingId) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/bookings'),
        headers: authHeaders(),
        body: jsonEncode({'listing_id': listingId}),
      );
      if (res.statusCode == 200 || res.statusCode == 201) {
        final body = jsonDecode(res.body);
        final id = body is Map ? (body['id'] ?? body['booking_id']) : null;
        await refresh();
        if (id == null) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Seat held, but no booking id found: ${res.body}'),
            ),
          );
          return;
        }
        if (!mounted) return;
        await payForBooking(context, id as int);
        if (mounted) refresh();
      } else {
        messenger.showSnackBar(SnackBar(content: Text(errorText(res))));
      }
    } catch (e) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not reach the server')),
      );
    }
  }

  Future<void> logout() async {
    authToken = null;
    userRole = 'passenger';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    await prefs.remove('role');
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Available rides'),
        actions: [
          if (userRole != 'driver')
            IconButton(
              icon: const Icon(Icons.receipt_long),
              tooltip: 'My bookings',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const MyBookingsScreen()),
                );
                if (mounted) refresh();
              },
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: refresh,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Sign out',
            onPressed: logout,
          ),
        ],
      ),
      floatingActionButton: userRole == 'driver'
          ? FloatingActionButton.extended(
              onPressed: () async {
                final posted = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => const PostRideScreen()),
                );
                if (posted == true && mounted) refresh();
              },
              icon: const Icon(Icons.add),
              label: const Text('Post a ride'),
            )
          : null,
      body: FutureBuilder<List<dynamic>>(
        future: listings,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Failed: ${snap.error}'));
          }
          final items = snap.data!;
          if (items.isEmpty) return const Center(child: Text('No rides yet'));
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              itemBuilder: (_, i) => RideCard(
                ride: items[i],
                onBook: userRole == 'driver'
                    ? null
                    : () => book(items[i]['id'] as int),
              ),
            ),
          );
        },
      ),
    );
  }
}

class RideCard extends StatelessWidget {
  final Map<String, dynamic> ride;
  final VoidCallback? onBook;
  const RideCard({super.key, required this.ride, this.onBook});

  String formatTime(String iso) {
    final t = DateTime.parse(iso).toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    final ampm = t.hour >= 12 ? 'PM' : 'AM';
    return '${months[t.month - 1]} ${t.day}, $h:$m $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final seats = ride['seats_available'] as int;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.trip_origin, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${ride['origin_stop']}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.location_on, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${ride['destination_stop']}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(formatTime(ride['departure_time'])),
                Text('$seats seat${seats == 1 ? '' : 's'} left'),
                Text(
                  '₦${ride['price_ngn']}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            if (onBook != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: seats > 0 ? onBook : null,
                  child: const Text('Book seat'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------- MY BOOKINGS

class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen> {
  late Future<List<dynamic>> bookings = fetchBookings();

  Future<List<dynamic>> fetchBookings() async {
    final res = await http.get(
      Uri.parse('$baseUrl/bookings/me'),
      headers: authHeaders(),
    );
    if (res.statusCode != 200) throw Exception(errorText(res));
    return jsonDecode(res.body) as List<dynamic>;
  }

  Future<void> refresh() async {
    setState(() {
      bookings = fetchBookings();
    });
    try {
      await bookings;
    } catch (_) {}
  }

  Future<void> cancel(Map<String, dynamic> b) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = b['status'] == 'confirmed';
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Cancel this booking?'),
        content: Text(
          confirmed
              ? 'Refunds are not set up yet, so a cancelled paid booking '
                    'will not be refunded automatically.'
              : 'Your held seat will be released.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep booking'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel booking'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/bookings/${b['id']}/cancel'),
        headers: authHeaders(),
      );
      if (res.statusCode == 200 || res.statusCode == 201) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Booking cancelled')),
        );
      } else {
        messenger.showSnackBar(SnackBar(content: Text(errorText(res))));
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not reach the server')),
      );
    }
    if (mounted) refresh();
  }

  Future<void> payNow(int id) async {
    await payForBooking(context, id);
    if (mounted) refresh();
  }

  String statusLabel(String s) {
    switch (s) {
      case 'pending_payment':
        return 'Awaiting payment';
      case 'confirmed':
        return 'Confirmed';
      case 'expired':
        return 'Expired';
      case 'cancelled':
        return 'Cancelled';
      default:
        return s;
    }
  }

  Color statusColor(String s) {
    switch (s) {
      case 'confirmed':
        return Colors.green;
      case 'pending_payment':
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My bookings'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: refresh,
          ),
        ],
      ),
      body: FutureBuilder<List<dynamic>>(
        future: bookings,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Failed: ${snap.error}'));
          }
          final items = snap.data!;
          if (items.isEmpty) {
            return const Center(child: Text('No bookings yet'));
          }
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final b = items[i] as Map<String, dynamic>;
                final status = '${b['status']}';
                final route =
                    (b['origin_stop'] != null && b['destination_stop'] != null)
                    ? '${b['origin_stop']} → ${b['destination_stop']}'
                    : 'Ride #${b['listing_id']}';
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          route,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (b['departure_time'] != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Departs ${formatDeparture(b['departure_time'])}',
                          ),
                        ],
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Chip(
                              label: Text(statusLabel(status)),
                              backgroundColor: statusColor(status)
                                  .withOpacity(0.15),
                              side: BorderSide.none,
                            ),
                            Text(
                              '₦${b['amount_ngn']}',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        if (status == 'pending_payment' ||
                            status == 'confirmed') ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (status == 'pending_payment')
                                FilledButton(
                                  onPressed: () => payNow(b['id'] as int),
                                  child: const Text('Pay now'),
                                ),
                              if (status == 'pending_payment')
                                const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () => cancel(b),
                                child: const Text('Cancel'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------- POST RIDE

class PostRideScreen extends StatefulWidget {
  const PostRideScreen({super.key});

  @override
  State<PostRideScreen> createState() => _PostRideScreenState();
}

class _PostRideScreenState extends State<PostRideScreen> {
  List<dynamic> stops = [];
  bool loadingStops = true;
  int? originId;
  int? destId;
  DateTime? departure;
  final seats = TextEditingController(text: '3');
  final price = TextEditingController();
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    loadStops();
  }

  Future<void> loadStops() async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/stops'),
        headers: authHeaders(),
      );
      if (res.statusCode == 200) {
        stops = jsonDecode(res.body) as List<dynamic>;
      } else {
        error = errorText(res);
      }
    } catch (_) {
      error = 'Could not load stops';
    }
    if (mounted) setState(() => loadingStops = false);
  }

  Future<void> pickDeparture() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 90)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 7, minute: 30),
    );
    if (time == null) return;
    setState(() {
      departure = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> submit() async {
    final s = int.tryParse(seats.text.trim());
    final p = int.tryParse(price.text.trim());
    if (originId == null ||
        destId == null ||
        departure == null ||
        s == null ||
        s < 1 ||
        p == null ||
        p < 1) {
      setState(() => error = 'Fill in every field');
      return;
    }
    if (originId == destId) {
      setState(() => error = 'Origin and destination must be different');
      return;
    }
    if (!departure!.isAfter(DateTime.now())) {
      setState(() => error = 'Pick a departure time in the future');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/listings'),
        headers: authHeaders(),
        body: jsonEncode({
          'origin_stop_id': originId,
          'destination_stop_id': destId,
          'departure_time': departure!.toUtc().toIso8601String(),
          'seats_total': s,
          'price_ngn': p,
        }),
      );
      if (res.statusCode == 200 || res.statusCode == 201) {
        if (!mounted) return;
        Navigator.pop(context, true);
        return;
      }
      setState(() => error = errorText(res));
    } catch (_) {
      setState(() => error = 'Could not reach the server');
    }
    if (mounted) setState(() => saving = false);
  }

  List<DropdownMenuItem<int>> stopItems() => stops
      .map(
        (s) => DropdownMenuItem<int>(
          value: s['id'] as int,
          child: Text('${s['name'] ?? s['id']}'),
        ),
      )
      .toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Post a ride')),
      body: loadingStops
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(24),
                  children: [
                    DropdownButtonFormField<int>(
                      value: originId,
                      items: stopItems(),
                      onChanged: (v) => setState(() => originId = v),
                      decoration: const InputDecoration(
                        labelText: 'From',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: destId,
                      items: stopItems(),
                      onChanged: (v) => setState(() => destId = v),
                      decoration: const InputDecoration(
                        labelText: 'To',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: pickDeparture,
                      icon: const Icon(Icons.schedule),
                      label: Text(
                        departure == null
                            ? 'Pick date and time'
                            : formatDeparture(departure!.toIso8601String()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: seats,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Seats available',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: price,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Price per seat (₦)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(error!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: saving ? null : submit,
                      child: saving
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Post ride'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

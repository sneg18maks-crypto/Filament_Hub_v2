import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'models.dart';

/// Клиент Moonraker (Klipper). Для других принтеров делается свой класс с теми же методами.
class PrinterApi {
  final String host;
  final int port;
  PrinterApi(this.host, [this.port = 7125]);

  String get base => 'http://$host:$port';
  static double _d(dynamic v) => v is num ? v.toDouble() : 0.0;

  Future<bool> ping() async {
    try {
      final r = await http.get(Uri.parse('$base/server/info')).timeout(const Duration(seconds: 3));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<PrinterStatus> status() async {
    final r = await http
        .get(Uri.parse('$base/printer/objects/query?extruder&heater_bed&print_stats&display_status&fan&gcode_move'))
        .timeout(const Duration(seconds: 3));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    final s = jsonDecode(r.body)['result']['status'] as Map;
    final ex = (s['extruder'] ?? {}) as Map;
    final bd = (s['heater_bed'] ?? {}) as Map;
    final ps = (s['print_stats'] ?? {}) as Map;
    final ds = (s['display_status'] ?? {}) as Map;
    final fn = (s['fan'] ?? {}) as Map;
    final gm = (s['gcode_move'] ?? {}) as Map;
    final info = (ps['info'] ?? {}) as Map;
    final progress = _d(ds['progress']);
    final elapsed = Duration(seconds: _d(ps['print_duration']).round());
    final remaining = progress > 0.01
        ? Duration(seconds: (elapsed.inSeconds * (1 - progress) / progress).round())
        : Duration.zero;
    final sf = _d(gm['speed_factor']);
    return PrinterStatus(
      connected: true,
      state: (ps['state'] ?? 'standby') as String,
      nozzle: _d(ex['temperature']),
      nozzleTarget: _d(ex['target']),
      bed: _d(bd['temperature']),
      bedTarget: _d(bd['target']),
      progress: progress,
      file: (ps['filename'] ?? '') as String,
      layer: (info['current_layer'] as num?)?.toInt() ?? 0,
      totalLayers: (info['total_layer'] as num?)?.toInt() ?? 0,
      speedPct: sf > 0 ? (sf * 100).round() : 100,
      elapsed: elapsed,
      remaining: remaining,
      fanPart: _d(fn['speed']),
    );
  }

  Future<void> _post(String path) async {
    final r = await http.post(Uri.parse('$base$path')).timeout(const Duration(seconds: 8));
    if (r.statusCode >= 400) throw Exception('Принтер ответил ${r.statusCode}: ${r.body}');
  }

  Future<void> pause() => _post('/printer/print/pause');
  Future<void> resume() => _post('/printer/print/resume');
  Future<void> cancel() => _post('/printer/print/cancel');
  Future<void> emergencyStop() => _post('/printer/emergency_stop');
  Future<void> startPrint(String name) =>
      _post('/printer/print/start?filename=${Uri.encodeQueryComponent(name)}');
  Future<void> gcode(String script) => _post('/printer/gcode/script?script=${Uri.encodeQueryComponent(script)}');
  Future<void> setNozzle(int t) => gcode('M104 S$t');
  Future<void> setBed(int t) => gcode('M140 S$t');
  Future<void> setSpeed(int pct) => gcode('M220 S$pct');
  Future<void> setFan(int i, double v) {
    final p = const [0, 2, 3][i.clamp(0, 2)];
    return gcode('M106 P$p S${(v * 255).round()}');
  }

  Future<void> home([String axes = '']) => gcode(axes.isEmpty ? 'G28' : 'G28 $axes');
  Future<void> motorsOff() => gcode('M84');
  Future<void> move(String axis, double d) =>
      gcode('G91\nG1 $axis$d F${axis == 'Z' ? 600 : 6000}\nG90');
  Future<void> extrude(double d) => gcode('M83\nG1 E$d F300');

  Future<List<GcodeFile>> listFiles() async {
    final r = await http.get(Uri.parse('$base/server/files/list?root=gcodes')).timeout(const Duration(seconds: 6));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    final list = jsonDecode(r.body)['result'] as List;
    final out = list
        .map((e) => GcodeFile(
              name: e['path'] as String,
              sizeMb: _d(e['size']) / 1048576,
              modified: DateTime.fromMillisecondsSinceEpoch((_d(e['modified']) * 1000).toInt()),
            ))
        .toList();
    out.sort((a, b) => b.modified.compareTo(a.modified));
    return out;
  }

  Future<void> deleteFile(String name) async {
    final r = await http
        .delete(Uri.parse('$base/server/files/gcodes/${Uri.encodeComponent(name)}'))
        .timeout(const Duration(seconds: 8));
    if (r.statusCode >= 400) throw Exception('Не удалось удалить (${r.statusCode})');
  }

  /// Загрузка G-code на принтер по Wi-Fi и (опционально) мгновенный старт печати.
  Future<void> upload(String name, List<int> bytes, {bool print = true}) async {
    final req = http.MultipartRequest('POST', Uri.parse('$base/server/files/upload'))
      ..fields['print'] = print ? 'true' : 'false'
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: name));
    final res = await req.send().timeout(const Duration(minutes: 10));
    if (res.statusCode >= 300) {
      final body = await res.stream.bytesToString();
      throw Exception('Ошибка загрузки (${res.statusCode}): $body');
    }
  }

  /// Поиск Moonraker в локальной сети (сканирует подсеть телефона по порту).
  static Future<List<String>> discover({int port = 7125}) async {
    String? prefix;
    final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final i in ifaces) {
      for (final a in i.addresses) {
        final ip = a.address;
        if (!a.isLoopback && (ip.startsWith('192.168.') || ip.startsWith('10.') || ip.startsWith('172.'))) {
          final p = ip.split('.');
          prefix = '${p[0]}.${p[1]}.${p[2]}';
          break;
        }
      }
      if (prefix != null) break;
    }
    if (prefix == null) return [];
    final found = <String>[];
    await Future.wait(List.generate(254, (i) async {
      final ip = '$prefix.${i + 1}';
      try {
        final s = await Socket.connect(ip, port, timeout: const Duration(milliseconds: 500));
        s.destroy();
        found.add(ip);
      } catch (_) {}
    }));
    found.sort();
    return found;
  }
}

/// Клиент сервера нарезки (server/slicer_server.py на ПК или Raspberry Pi).
class SlicerClient {
  final String url;
  SlicerClient(String u) : url = u.trim().replaceAll(RegExp(r'/+$'), '');

  Future<bool> ping() async {
    try {
      final r = await http.get(Uri.parse('$url/health')).timeout(const Duration(seconds: 3));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List> slice(String name, Uint8List bytes, {double layer = 0.2, int infill = 15, bool supports = false}) async {
    final req = http.MultipartRequest('POST', Uri.parse('$url/slice'))
      ..fields['layer'] = layer.toString()
      ..fields['infill'] = infill.toString()
      ..fields['supports'] = supports ? '1' : '0'
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: name));
    final res = await req.send().timeout(const Duration(minutes: 15));
    final body = await res.stream.toBytes();
    if (res.statusCode != 200) {
      throw Exception('Сервер нарезки: ${utf8.decode(body, allowMalformed: true)}');
    }
    return Uint8List.fromList(body);
  }
}

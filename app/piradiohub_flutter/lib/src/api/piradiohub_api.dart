import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/radio_device.dart';
import '../models/station.dart';

abstract class PiRadioHubApiClient {
  String get baseUrl;
  String get authToken;
  String get displayName;

  Future<List<RadioDevice>> listDevices();
  Future<List<RadioDevice>> refreshDevices();
  Future<RadioDevice> refreshDevice(int deviceId);
  Future<List<Station>> listStations();
  Future<RadioDevice> createDevice(RadioDevice device);
  Future<RadioDevice> updateDevice(RadioDevice device);
  Future<void> deleteDevice(int deviceId);
  Future<void> reorderDevices(List<int> deviceIds);
  Future<Station> createStation(Station station);
  Future<Station> updateStation(Station station);
  Future<Station> validateStation(int stationId);
  Future<void> deleteStation(int stationId);
  Future<void> reorderStations(List<int> stationIds);
  Future<void> playStation({required int deviceId, required int stationId});
  Future<void> sendDeviceCommand({
    required int deviceId,
    required DeviceCommand command,
  });
  Future<void> setVolume({required int deviceId, required int volume});
  Future<void> stopAll();
}

abstract class PiRadioHubDeviceEvents {
  Stream<List<RadioDevice>> watchDevices();
}

enum DeviceCommand {
  stop('stop'),
  pause('pause'),
  resume('resume'),
  restartStream('restart-stream'),
  restartMpd('restart-mpd'),
  reboot('reboot');

  const DeviceCommand(this.path);

  final String path;
}

class PiRadioHubApi implements PiRadioHubApiClient, PiRadioHubDeviceEvents {
  PiRadioHubApi({
    String baseUrl = _defaultBaseUrl,
    this.authToken = _defaultAuthToken,
    http.Client? client,
  }) : baseUrl = _normalizeBaseUrl(baseUrl),
       _client = client ?? http.Client();

  factory PiRadioHubApi.fromEnvironment() {
    return PiRadioHubApi(
      baseUrl: const String.fromEnvironment(
        'PIRADIOHUB_CONTROLLER_URL',
        defaultValue: _defaultBaseUrl,
      ),
      authToken: const String.fromEnvironment(
        'PIRADIOHUB_AUTH_TOKEN',
        defaultValue: _defaultAuthToken,
      ),
    );
  }

  static const _defaultBaseUrl = 'http://127.0.0.1:8000/api/v1';
  static const _defaultAuthToken = 'change-me-app-token';

  @override
  final String baseUrl;

  @override
  final String authToken;

  final http.Client _client;

  @override
  String get displayName => baseUrl;

  @override
  Future<List<RadioDevice>> listDevices() async {
    final data = await _requestJson('GET', '/devices');
    if (data == null) {
      return [];
    }
    return (data as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(RadioDevice.fromJson)
        .toList();
  }

  @override
  Future<List<RadioDevice>> refreshDevices() async {
    final devices = await listDevices();
    await Future.wait(
      devices.map((device) => _refreshDeviceStatus(device.id)),
      eagerError: false,
    );
    return listDevices();
  }

  @override
  Future<RadioDevice> refreshDevice(int deviceId) async {
    await _refreshDeviceStatus(deviceId);
    final devices = await listDevices();
    return devices.firstWhere(
      (device) => device.id == deviceId,
      orElse: () => throw PiRadioHubApiException('Device not found'),
    );
  }

  @override
  Future<List<Station>> listStations() async {
    final data = await _requestJson('GET', '/stations');
    if (data == null) {
      return [];
    }
    return (data as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(Station.fromJson)
        .toList();
  }

  @override
  Future<RadioDevice> createDevice(RadioDevice device) async {
    final data = await _requestJson(
      'POST',
      '/devices',
      body: device.toCreateJson(),
    );
    return RadioDevice.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<RadioDevice> updateDevice(RadioDevice device) async {
    final data = await _requestJson(
      'PUT',
      '/devices/${device.id}',
      body: device.toCreateJson(),
    );
    return RadioDevice.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<void> deleteDevice(int deviceId) async {
    await _requestJson('DELETE', '/devices/$deviceId');
  }

  @override
  Future<void> reorderDevices(List<int> deviceIds) async {
    await _requestJson('PUT', '/devices/order', body: {'ids': deviceIds});
  }

  @override
  Future<Station> createStation(Station station) async {
    final data = await _requestJson(
      'POST',
      '/stations',
      body: station.toCreateJson(),
    );
    return Station.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<Station> updateStation(Station station) async {
    final data = await _requestJson(
      'PUT',
      '/stations/${station.id}',
      body: station.toCreateJson(),
    );
    return Station.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<void> deleteStation(int stationId) async {
    await _requestJson('DELETE', '/stations/$stationId');
  }

  @override
  Future<Station> validateStation(int stationId) async {
    final data = await _requestJson('POST', '/stations/$stationId/validate');
    return Station.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<void> reorderStations(List<int> stationIds) async {
    await _requestJson('PUT', '/stations/order', body: {'ids': stationIds});
  }

  @override
  Future<void> playStation({
    required int deviceId,
    required int stationId,
  }) async {
    await _requestJson(
      'POST',
      '/devices/$deviceId/play',
      body: {'station_id': stationId},
    );
  }

  @override
  Future<void> sendDeviceCommand({
    required int deviceId,
    required DeviceCommand command,
  }) async {
    await _requestJson('POST', '/devices/$deviceId/${command.path}');
  }

  @override
  Future<void> setVolume({required int deviceId, required int volume}) async {
    await _requestJson(
      'POST',
      '/devices/$deviceId/volume',
      body: {'volume': volume},
    );
  }

  @override
  Future<void> stopAll() async {
    await _requestJson('POST', '/group/stop-all');
  }

  @override
  Stream<List<RadioDevice>> watchDevices() async* {
    while (true) {
      try {
        await for (final devices in _watchDevicesOnce()) {
          yield devices;
        }
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
  }

  Future<void> _refreshDeviceStatus(int deviceId) async {
    await _requestJson(
      'GET',
      '/devices/$deviceId/status',
      allowErrorStatusWithJsonBody: true,
    );
  }

  Future<dynamic> _requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool allowErrorStatusWithJsonBody = false,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final headers = {
      'Accept': 'application/json',
      if (authToken.isNotEmpty) 'Authorization': 'Bearer $authToken',
      if (body != null) 'Content-Type': 'application/json',
    };

    final response = await _send(
      method,
      uri,
      headers,
      body,
    ).timeout(const Duration(seconds: 12));
    final decoded = response.body.isEmpty ? null : jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded;
    }
    if (allowErrorStatusWithJsonBody && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw PiRadioHubApiException(
      _errorMessage(decoded) ?? 'Request failed with ${response.statusCode}',
    );
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic>? body,
  ) {
    final encodedBody = body == null ? null : jsonEncode(body);
    return switch (method) {
      'GET' => _client.get(uri, headers: headers),
      'POST' => _client.post(uri, headers: headers, body: encodedBody),
      'PUT' => _client.put(uri, headers: headers, body: encodedBody),
      'DELETE' => _client.delete(uri, headers: headers),
      _ => throw UnsupportedError('Unsupported method $method'),
    };
  }

  Stream<List<RadioDevice>> _watchDevicesOnce() async* {
    final request = http.Request('GET', Uri.parse('$baseUrl/events'));
    request.headers['Accept'] = 'text/event-stream';
    if (authToken.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $authToken';
    }

    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PiRadioHubApiException(
        'Event stream failed with ${response.statusCode}',
      );
    }

    var event = '';
    final data = StringBuffer();
    await for (final line
        in response.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (line.isEmpty) {
        if (event == 'devices' && data.isNotEmpty) {
          final decoded = jsonDecode(data.toString()) as List<dynamic>;
          yield decoded
              .cast<Map<String, dynamic>>()
              .map(RadioDevice.fromJson)
              .toList();
        }
        event = '';
        data.clear();
        continue;
      }
      if (line.startsWith(':')) {
        continue;
      }
      if (line.startsWith('event:')) {
        event = line.substring('event:'.length).trim();
        continue;
      }
      if (line.startsWith('data:')) {
        if (data.isNotEmpty) {
          data.write('\n');
        }
        data.write(line.substring('data:'.length).trim());
      }
    }
  }
}

class DemoPiRadioHubApi implements PiRadioHubApiClient {
  DemoPiRadioHubApi()
    : _devices = [
        const RadioDevice(
          id: 1,
          name: 'Living Room',
          host: 'living-room-pi.local',
          agentPort: 8081,
          mpdPort: 6600,
          state: RadioDeviceState.playing,
          lastStationId: 1,
          desiredState: 'playing',
          desiredStationId: 1,
          preferredVolume: 70,
          currentStation: 'BBC World Service',
          currentUrl: 'https://stream.live.vc.bbcmedia.co.uk/bbc_world_service',
          currentTitle: 'World Business Report',
          volume: 70,
        ),
        const RadioDevice(
          id: 2,
          name: 'Laboratory',
          host: 'lab-pi.local',
          agentPort: 8081,
          mpdPort: 6600,
          state: RadioDeviceState.stopped,
          desiredState: 'stopped',
          preferredVolume: 45,
          volume: 45,
        ),
      ],
      _stations = [
        const Station(
          id: 1,
          name: 'BBC World Service',
          url: 'https://stream.live.vc.bbcmedia.co.uk/bbc_world_service',
          category: 'News',
          favorite: true,
          validationStatus: 'ok',
          contentType: 'audio/mpeg',
        ),
        const Station(
          id: 2,
          name: 'SomaFM Groove Salad',
          url: 'https://ice1.somafm.com/groovesalad-128-mp3',
          category: 'Ambient',
          favorite: false,
          validationStatus: 'ok',
          contentType: 'audio/mpeg',
        ),
      ];

  final List<RadioDevice> _devices;
  final List<Station> _stations;
  var _nextDeviceId = 3;
  var _nextStationId = 3;

  @override
  String get authToken => '';

  @override
  String get baseUrl => 'demo://local';

  @override
  String get displayName => 'Demo mode - simulated Raspberry Pi zones';

  @override
  Future<RadioDevice> createDevice(RadioDevice device) async {
    await _latency();
    final created = RadioDevice(
      id: _nextDeviceId++,
      name: device.name,
      host: device.host,
      agentPort: device.agentPort,
      mpdPort: device.mpdPort,
      state: RadioDeviceState.stopped,
      desiredState: 'stopped',
      preferredVolume: 50,
      volume: 50,
    );
    _devices.add(created);
    return created;
  }

  @override
  Future<RadioDevice> updateDevice(RadioDevice device) async {
    await _latency();
    _replaceDevice(
      device.id,
      (existing) => existing.copyWith(
        name: device.name,
        host: device.host,
        agentPort: device.agentPort,
        mpdPort: device.mpdPort,
      ),
    );
    return _deviceById(device.id);
  }

  @override
  Future<void> deleteDevice(int deviceId) async {
    await _latency();
    final index = _devices.indexWhere((device) => device.id == deviceId);
    if (index == -1) {
      throw PiRadioHubApiException('Device not found');
    }
    _devices.removeAt(index);
  }

  @override
  Future<Station> createStation(Station station) async {
    await _latency();
    final created = Station(
      id: _nextStationId++,
      name: station.name,
      url: station.url,
      category: station.category,
      favorite: station.favorite,
      validationStatus: 'unchecked',
    );
    _stations.add(created);
    return created;
  }

  @override
  Future<Station> updateStation(Station station) async {
    await _latency();
    final index = _stations.indexWhere((item) => item.id == station.id);
    if (index == -1) {
      throw PiRadioHubApiException('Station not found');
    }
    _stations[index] = station;
    return station;
  }

  @override
  Future<Station> validateStation(int stationId) async {
    await _latency();
    final station = _stationById(stationId).copyWith(
      validationStatus: 'ok',
      validationMessage: 'reachable',
      contentType: 'audio/mpeg',
      lastChecked: DateTime.now().toUtc().toIso8601String(),
    );
    final index = _stations.indexWhere((item) => item.id == stationId);
    _stations[index] = station;
    return station;
  }

  @override
  Future<void> reorderDevices(List<int> deviceIds) async {
    await _latency();
    _reorder(_devices, deviceIds, (device) => device.id, 'Device');
  }

  @override
  Future<void> reorderStations(List<int> stationIds) async {
    await _latency();
    _reorder(_stations, stationIds, (station) => station.id, 'Station');
  }

  @override
  Future<void> deleteStation(int stationId) async {
    await _latency();
    final index = _stations.indexWhere((station) => station.id == stationId);
    if (index == -1) {
      throw PiRadioHubApiException('Station not found');
    }
    final stationName = _stations[index].name;
    _stations.removeAt(index);
    for (var index = 0; index < _devices.length; index += 1) {
      final device = _devices[index];
      if (device.currentStation == stationName) {
        _devices[index] = device.copyWith(
          state: RadioDeviceState.stopped,
          clearCurrentStation: true,
          clearCurrentUrl: true,
          clearCurrentTitle: true,
          clearLastStationId: device.lastStationId == stationId,
          clearDesiredStationId: device.desiredStationId == stationId,
        );
      } else if (device.lastStationId == stationId ||
          device.desiredStationId == stationId) {
        _devices[index] = device.copyWith(
          clearLastStationId: device.lastStationId == stationId,
          clearDesiredStationId: device.desiredStationId == stationId,
        );
      }
    }
  }

  @override
  Future<List<RadioDevice>> listDevices() async {
    await _latency();
    return List.unmodifiable(_devices);
  }

  @override
  Future<List<Station>> listStations() async {
    await _latency();
    return List.unmodifiable(_stations);
  }

  @override
  Future<void> playStation({
    required int deviceId,
    required int stationId,
  }) async {
    await _latency();
    final station = _stationById(stationId);
    _replaceDevice(
      deviceId,
      (device) => device.copyWith(
        state: RadioDeviceState.playing,
        lastStationId: station.id,
        desiredState: 'playing',
        desiredStationId: station.id,
        preferredVolume: device.volume ?? 50,
        currentStation: station.name,
        currentUrl: station.url,
        currentTitle: _demoNowPlayingForStation(station),
        volume: device.volume ?? 50,
        clearError: true,
      ),
    );
  }

  @override
  Future<List<RadioDevice>> refreshDevices() async {
    await _latency();
    for (var index = 0; index < _devices.length; index += 1) {
      final device = _devices[index];
      if (device.state == RadioDeviceState.rebooting) {
        _devices[index] = device.copyWith(
          state: RadioDeviceState.stopped,
          clearError: true,
        );
      }
    }
    return List.unmodifiable(_devices);
  }

  @override
  Future<RadioDevice> refreshDevice(int deviceId) async {
    await _latency();
    _replaceDevice(deviceId, (device) {
      if (device.state == RadioDeviceState.rebooting) {
        return device.copyWith(state: RadioDeviceState.stopped);
      }
      return device;
    });
    return _deviceById(deviceId);
  }

  @override
  Future<void> sendDeviceCommand({
    required int deviceId,
    required DeviceCommand command,
  }) async {
    await _latency();
    _replaceDevice(deviceId, (device) {
      return switch (command) {
        DeviceCommand.stop => device.copyWith(
          state: RadioDeviceState.stopped,
          desiredState: 'stopped',
          clearCurrentStation: true,
          clearCurrentUrl: true,
          clearCurrentTitle: true,
        ),
        DeviceCommand.pause => device.copyWith(
          state: RadioDeviceState.paused,
          desiredState: 'paused',
        ),
        DeviceCommand.resume => _resumeDemoDevice(device),
        DeviceCommand.restartStream => _resumeDemoDevice(
          device,
        ).copyWith(clearError: true),
        DeviceCommand.restartMpd => device.copyWith(
          state: RadioDeviceState.stopped,
          desiredState: 'recovering',
          clearCurrentStation: true,
          clearCurrentUrl: true,
          clearCurrentTitle: true,
          clearError: true,
        ),
        DeviceCommand.reboot => device.copyWith(
          state: RadioDeviceState.rebooting,
          desiredState: 'recovering',
          clearError: true,
        ),
      };
    });
  }

  String _demoNowPlayingForStation(Station station) {
    return switch (station.name) {
      'BBC World Service' => 'World Business Report',
      'SomaFM Groove Salad' => 'Antenna Theory - Late Night Drift',
      _ => 'Live program',
    };
  }

  @override
  Future<void> setVolume({required int deviceId, required int volume}) async {
    await _latency();
    _replaceDevice(
      deviceId,
      (device) => device.copyWith(volume: volume, preferredVolume: volume),
    );
  }

  @override
  Future<void> stopAll() async {
    await _latency();
    for (var index = 0; index < _devices.length; index += 1) {
      _devices[index] = _devices[index].copyWith(
        state: RadioDeviceState.stopped,
        desiredState: 'stopped',
        clearCurrentStation: true,
        clearCurrentUrl: true,
        clearCurrentTitle: true,
      );
    }
  }

  RadioDevice _resumeDemoDevice(RadioDevice device) {
    final station = _stationByIdOrFirst(device.lastStationId);
    return device.copyWith(
      state: RadioDeviceState.playing,
      lastStationId: station.id,
      desiredState: 'playing',
      desiredStationId: station.id,
      currentStation: station.name,
      currentUrl: station.url,
      currentTitle: device.currentTitle ?? _demoNowPlayingForStation(station),
    );
  }

  void _replaceDevice(
    int deviceId,
    RadioDevice Function(RadioDevice device) update,
  ) {
    final index = _devices.indexWhere((device) => device.id == deviceId);
    if (index == -1) {
      throw PiRadioHubApiException('Device not found');
    }
    _devices[index] = update(_devices[index]);
  }

  RadioDevice _deviceById(int deviceId) {
    for (final device in _devices) {
      if (device.id == deviceId) {
        return device;
      }
    }
    throw PiRadioHubApiException('Device not found');
  }

  Station _stationById(int stationId) {
    for (final station in _stations) {
      if (station.id == stationId) {
        return station;
      }
    }
    throw PiRadioHubApiException('Station not found');
  }

  Station _stationByIdOrFirst(int? stationId) {
    if (stationId != null) {
      for (final station in _stations) {
        if (station.id == stationId) {
          return station;
        }
      }
    }
    return _stations.first;
  }

  void _reorder<T>(
    List<T> items,
    List<int> orderedIds,
    int Function(T item) idOf,
    String label,
  ) {
    if (items.length != orderedIds.length) {
      throw PiRadioHubApiException('$label order is incomplete');
    }
    final byId = {for (final item in items) idOf(item): item};
    final seenIds = <int>{};
    final reordered = <T>[];
    for (final id in orderedIds) {
      if (!seenIds.add(id)) {
        throw PiRadioHubApiException('$label order contains duplicates');
      }
      final item = byId[id];
      if (item == null) {
        throw PiRadioHubApiException('$label not found');
      }
      reordered.add(item);
    }
    items
      ..clear()
      ..addAll(reordered);
  }

  Future<void> _latency() {
    return Future<void>.delayed(const Duration(milliseconds: 180));
  }
}

class PiRadioHubApiException implements Exception {
  PiRadioHubApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

String _normalizeBaseUrl(String value) {
  var normalized = value.trim();
  while (normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  if (!normalized.endsWith('/api/v1')) {
    normalized = '$normalized/api/v1';
  }
  return normalized;
}

String? _errorMessage(dynamic decoded) {
  if (decoded is Map<String, dynamic>) {
    return decoded['error'] as String? ??
        decoded['message'] as String? ??
        decoded['error_message'] as String?;
  }
  return null;
}

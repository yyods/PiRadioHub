import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piradiohub_app/src/api/piradiohub_api.dart';
import 'package:piradiohub_app/src/app.dart';
import 'package:piradiohub_app/src/models/radio_device.dart';
import 'package:piradiohub_app/src/models/station.dart';

void main() {
  test('demo api persists reordered devices and stations', () async {
    final api = DemoPiRadioHubApi();

    await api.reorderDevices([2, 1]);
    expect((await api.listDevices()).map((device) => device.id), [2, 1]);

    await api.reorderStations([2, 1]);
    expect((await api.listStations()).map((station) => station.id), [2, 1]);
  });

  testWidgets('dashboard smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(PiRadioHubApp(api: _FakeApi()));
    await tester.pump();

    expect(find.text('PiRadioHub'), findsOneWidget);
    expect(find.text('Living Room'), findsOneWidget);
    expect(find.text('Laboratory'), findsOneWidget);
    expect(find.text('Stop All'), findsOneWidget);
  });

  testWidgets('stations show now playing title for active stream', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(PiRadioHubApp(api: _FakeApi()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stations'));
    await tester.pumpAndSettle();

    expect(find.text('Living Room: World Business Report'), findsOneWidget);
  });

  testWidgets('device commands only show pending state on selected card', (
    WidgetTester tester,
  ) async {
    final api = _PendingDeviceActionApi();
    await tester.pumpWidget(PiRadioHubApp(api: api));
    await tester.pumpAndSettle();

    final livingRoomCard = _cardContaining('Living Room');
    final laboratoryCard = _cardContaining('Laboratory');

    expect(_buttonLabelIn(livingRoomCard, 'Stop'), findsOneWidget);
    expect(_buttonLabelIn(laboratoryCard, 'Play'), findsOneWidget);
    expect(
      tester
          .widget<ButtonStyleButton>(_buttonIn(laboratoryCard, 'Play'))
          .onPressed,
      isNotNull,
    );

    await tester.tap(_buttonLabelIn(livingRoomCard, 'Stop'));
    await tester.pump();

    expect(_buttonLabelIn(livingRoomCard, 'Working'), findsOneWidget);
    expect(_buttonLabelIn(laboratoryCard, 'Working'), findsNothing);
    expect(
      tester
          .widget<ButtonStyleButton>(_buttonIn(laboratoryCard, 'Play'))
          .onPressed,
      isNotNull,
    );

    api.completeStop();
    await tester.pumpAndSettle();

    expect(_buttonLabelIn(livingRoomCard, 'Play'), findsOneWidget);
  });

  testWidgets('play reuses the persisted last station without opening picker', (
    WidgetTester tester,
  ) async {
    final api = _ReplayCurrentStationApi();
    await tester.pumpWidget(PiRadioHubApp(api: api));
    await tester.pumpAndSettle();

    final livingRoomCard = _cardContaining('Living Room');
    expect(_buttonLabelIn(livingRoomCard, 'Play'), findsOneWidget);

    await tester.tap(_buttonLabelIn(livingRoomCard, 'Play'));
    await tester.pumpAndSettle();

    expect(api.playedStationIds, [1]);
    expect(find.text('SomaFM Groove Salad'), findsNothing);
    expect(_buttonLabelIn(livingRoomCard, 'Stop'), findsOneWidget);
  });

  testWidgets('play remembers a station chosen from the picker', (
    WidgetTester tester,
  ) async {
    final api = _RememberChosenStationApi();
    await tester.pumpWidget(PiRadioHubApp(api: api));
    await tester.pumpAndSettle();

    final livingRoomCard = _cardContaining('Living Room');
    await tester.tap(_buttonLabelIn(livingRoomCard, 'Play'));
    await tester.pumpAndSettle();

    expect(find.text('SomaFM Groove Salad'), findsOneWidget);
    await tester.tap(find.text('SomaFM Groove Salad'));
    await tester.pumpAndSettle();

    expect(api.playedStationIds, [2]);
    expect(_buttonLabelIn(livingRoomCard, 'Stop'), findsOneWidget);

    await tester.tap(_buttonLabelIn(livingRoomCard, 'Stop'));
    await tester.pumpAndSettle();
    expect(_buttonLabelIn(livingRoomCard, 'Play'), findsOneWidget);
    expect(find.text('SomaFM Groove Salad'), findsOneWidget);

    await tester.tap(_buttonLabelIn(livingRoomCard, 'Play'));
    await tester.pumpAndSettle();

    expect(api.playedStationIds, [2, 2]);
  });
}

Finder _cardContaining(String text) {
  return find.ancestor(of: find.text(text), matching: find.byType(Card)).first;
}

Finder _buttonIn(Finder parent, String label) {
  return find
      .ancestor(
        of: _buttonLabelIn(parent, label),
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton,
        ),
      )
      .first;
}

Finder _buttonLabelIn(Finder parent, String label) {
  return find.descendant(of: parent, matching: find.text(label));
}

class _FakeApi implements PiRadioHubApiClient {
  @override
  String get authToken => 'test-token';

  @override
  String get baseUrl => 'http://127.0.0.1:8000/api/v1';

  @override
  String get displayName => baseUrl;

  @override
  Future<RadioDevice> createDevice(RadioDevice device) async => device;

  @override
  Future<void> deleteDevice(int deviceId) async {}

  @override
  Future<void> reorderDevices(List<int> deviceIds) async {}

  @override
  Future<void> deleteStation(int stationId) async {}

  @override
  Future<void> reorderStations(List<int> stationIds) async {}

  @override
  Future<Station> createStation(Station station) async => station;

  @override
  Future<RadioDevice> updateDevice(RadioDevice device) async => device;

  @override
  Future<Station> updateStation(Station station) async => station;

  @override
  Future<Station> validateStation(int stationId) async {
    final stations = await listStations();
    return stations.firstWhere((station) => station.id == stationId);
  }

  @override
  Future<List<RadioDevice>> listDevices() async => const [
    RadioDevice(
      id: 1,
      name: 'Living Room',
      host: '127.0.0.1',
      agentPort: 8081,
      mpdPort: 6600,
      state: RadioDeviceState.playing,
      currentStation: 'BBC World Service',
      currentUrl: 'https://example.com/stream.mp3',
      currentTitle: 'World Business Report',
      volume: 70,
    ),
    RadioDevice(
      id: 2,
      name: 'Laboratory',
      host: '127.0.0.1',
      agentPort: 8081,
      mpdPort: 6600,
      state: RadioDeviceState.mpdError,
      errorMessage: 'MPD is not responding',
    ),
  ];

  @override
  Future<List<Station>> listStations() async => const [
    Station(
      id: 1,
      name: 'BBC World Service',
      url: 'https://example.com/stream.mp3',
      category: 'News',
      favorite: true,
    ),
  ];

  @override
  Future<void> playStation({
    required int deviceId,
    required int stationId,
  }) async {}

  @override
  Future<List<RadioDevice>> refreshDevices() => listDevices();

  @override
  Future<RadioDevice> refreshDevice(int deviceId) async {
    final devices = await listDevices();
    return devices.firstWhere((device) => device.id == deviceId);
  }

  @override
  Future<void> sendDeviceCommand({
    required int deviceId,
    required DeviceCommand command,
  }) async {}

  @override
  Future<void> setVolume({required int deviceId, required int volume}) async {}

  @override
  Future<void> stopAll() async {}
}

class _PendingDeviceActionApi extends _FakeApi {
  final Completer<void> _stopCompleter = Completer<void>();
  var _devices = const [
    RadioDevice(
      id: 1,
      name: 'Living Room',
      host: '127.0.0.1',
      agentPort: 8081,
      mpdPort: 6600,
      state: RadioDeviceState.playing,
      currentStation: 'BBC World Service',
      volume: 70,
    ),
    RadioDevice(
      id: 2,
      name: 'Laboratory',
      host: '127.0.0.1',
      agentPort: 8081,
      mpdPort: 6600,
      state: RadioDeviceState.stopped,
      volume: 45,
    ),
  ];

  @override
  Future<List<RadioDevice>> listDevices() async => _devices;

  @override
  Future<RadioDevice> refreshDevice(int deviceId) async {
    return _devices.firstWhere((device) => device.id == deviceId);
  }

  @override
  Future<void> sendDeviceCommand({
    required int deviceId,
    required DeviceCommand command,
  }) async {
    if (deviceId == 1 && command == DeviceCommand.stop) {
      await _stopCompleter.future;
      _devices = [
        _devices.first.copyWith(
          state: RadioDeviceState.stopped,
          clearCurrentTitle: true,
        ),
        _devices.last,
      ];
    }
  }

  void completeStop() {
    if (!_stopCompleter.isCompleted) {
      _stopCompleter.complete();
    }
  }
}

class _ReplayCurrentStationApi extends _FakeApi {
  final List<int> playedStationIds = [];
  var _devices = const [
    RadioDevice(
      id: 1,
      name: 'Living Room',
      host: '127.0.0.1',
      agentPort: 8081,
      mpdPort: 6600,
      state: RadioDeviceState.stopped,
      lastStationId: 1,
      volume: 70,
    ),
  ];

  @override
  Future<List<RadioDevice>> listDevices() async => _devices;

  @override
  Future<List<Station>> listStations() async => const [
    Station(
      id: 1,
      name: 'BBC World Service',
      url: 'https://example.com/bbc.mp3',
      category: 'News',
      favorite: true,
    ),
    Station(
      id: 2,
      name: 'SomaFM Groove Salad',
      url: 'https://example.com/soma.mp3',
      category: 'Ambient',
      favorite: false,
    ),
  ];

  @override
  Future<void> playStation({
    required int deviceId,
    required int stationId,
  }) async {
    playedStationIds.add(stationId);
    _devices = [
      _devices.first.copyWith(
        state: RadioDeviceState.playing,
        lastStationId: stationId,
        currentStation: 'BBC World Service',
      ),
    ];
  }

  @override
  Future<RadioDevice> refreshDevice(int deviceId) async => _devices.first;
}

class _RememberChosenStationApi extends _FakeApi {
  final List<int> playedStationIds = [];
  var _devices = const [
    RadioDevice(
      id: 1,
      name: 'Living Room',
      host: '127.0.0.1',
      agentPort: 8081,
      mpdPort: 6600,
      state: RadioDeviceState.stopped,
      volume: 70,
    ),
  ];

  @override
  Future<List<RadioDevice>> listDevices() async => _devices;

  @override
  Future<List<Station>> listStations() async => const [
    Station(
      id: 1,
      name: 'BBC World Service',
      url: 'https://example.com/bbc.mp3',
      category: 'News',
      favorite: true,
    ),
    Station(
      id: 2,
      name: 'SomaFM Groove Salad',
      url: 'https://example.com/soma.mp3',
      category: 'Ambient',
      favorite: false,
    ),
  ];

  @override
  Future<void> playStation({
    required int deviceId,
    required int stationId,
  }) async {
    playedStationIds.add(stationId);
    _devices = [
      _devices.first.copyWith(
        state: RadioDeviceState.playing,
        lastStationId: stationId,
        currentStation: stationId == 1
            ? 'BBC World Service'
            : 'SomaFM Groove Salad',
      ),
    ];
  }

  @override
  Future<void> sendDeviceCommand({
    required int deviceId,
    required DeviceCommand command,
  }) async {
    if (command == DeviceCommand.stop) {
      _devices = [
        _devices.first.copyWith(
          state: RadioDeviceState.stopped,
          clearCurrentStation: true,
          clearCurrentUrl: true,
          clearCurrentTitle: true,
        ),
      ];
    }
  }

  @override
  Future<RadioDevice> refreshDevice(int deviceId) async => _devices.first;
}

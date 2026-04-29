import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/piradiohub_api.dart';
import '../../models/radio_device.dart';
import '../../models/station.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.api});

  final PiRadioHubApiClient? api;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static const _fallbackRefreshInterval = Duration(seconds: 60);

  late PiRadioHubApiClient _api;
  var _selectedIndex = 0;
  var _loading = true;
  var _busy = false;
  var _statusRefreshInFlight = false;
  String? _error;
  Timer? _statusRefreshTimer;
  StreamSubscription<List<RadioDevice>>? _deviceEventsSubscription;
  final Set<int> _pendingDeviceIds = <int>{};
  final Map<int, int> _selectedStationByDeviceId = <int, int>{};
  final Map<int, int> _lastStationByDeviceId = <int, int>{};
  List<RadioDevice> _devices = [];
  List<Station> _stations = [];

  @override
  void initState() {
    super.initState();
    _api =
        widget.api ??
        (const bool.fromEnvironment('PIRADIOHUB_USE_CONTROLLER')
            ? PiRadioHubApi.fromEnvironment()
            : DemoPiRadioHubApi());
    _load();
    _connectDeviceEvents();
    _statusRefreshTimer = Timer.periodic(
      _fallbackRefreshInterval,
      (_) => _refreshCachedDeviceStatuses(),
    );
  }

  @override
  void dispose() {
    _statusRefreshTimer?.cancel();
    _deviceEventsSubscription?.cancel();
    super.dispose();
  }

  void _connectDeviceEvents() {
    final eventsApi = _api is PiRadioHubDeviceEvents
        ? _api as PiRadioHubDeviceEvents
        : null;
    if (eventsApi == null) {
      return;
    }
    _deviceEventsSubscription = eventsApi.watchDevices().listen(
      (devices) {
        if (!mounted || _pendingDeviceIds.isNotEmpty) {
          return;
        }
        setState(() {
          _devices = devices;
          _rememberCurrentStations(devices);
          _error = null;
        });
      },
      onError: (Object error) {
        if (!mounted) {
          return;
        }
        setState(() {
          _error = error.toString();
        });
      },
    );
  }

  Future<void> _load({bool refreshStatuses = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devices = refreshStatuses
          ? await _api.refreshDevices()
          : await _api.listDevices();
      final stations = await _api.listStations();
      if (!mounted) {
        return;
      }

      setState(() {
        _devices = devices;
        _stations = stations;
        _rememberCurrentStations(devices, stations);
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshCachedDeviceStatuses() async {
    if (_statusRefreshInFlight ||
        _loading ||
        _busy ||
        _pendingDeviceIds.isNotEmpty) {
      return;
    }
    _statusRefreshInFlight = true;
    try {
      final devices = await _api.listDevices();
      if (!mounted) {
        return;
      }
      setState(() {
        _devices = devices;
        _rememberCurrentStations(devices);
        _error = null;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
      });
    } finally {
      _statusRefreshInFlight = false;
    }
  }

  Future<void> _runAction(
    String successMessage,
    Future<void> Function() action,
  ) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(successMessage)));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('PiRadioHub'),
        actions: [
          IconButton(
            tooltip: 'Refresh status',
            onPressed: _busy ? null : () => _load(refreshStatuses: true),
            icon: const Icon(Icons.sync),
          ),
          IconButton(
            tooltip: 'Controller settings',
            onPressed: _busy ? null : _showSettingsDialog,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: _loading && _devices.isEmpty && _stations.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: () => _load(refreshStatuses: true),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    _ConnectionBanner(
                      label: _api.displayName,
                      error: _error,
                      busy: _busy || _loading,
                    ),
                    const SizedBox(height: 12),
                    switch (_selectedIndex) {
                      0 => _DashboardTab(
                        devices: _devices,
                        stations: _stations,
                        busy: _busy,
                        pendingDeviceIds: _pendingDeviceIds,
                        selectedStationIds: _selectedStationByDeviceId,
                        lastStationIds: _lastStationByDeviceId,
                        onStopAll: () =>
                            _runAction('Stop all sent', _api.stopAll),
                        onPlay: _playDevice,
                        onChangeStation: _chooseStationForDevice,
                        onStop: (device) =>
                            _runDeviceCommand(device, DeviceCommand.stop),
                        onVolume: _setDeviceVolume,
                        onCommand: _confirmAndRunDeviceCommand,
                      ),
                      1 => _StationsTab(
                        stations: _stations,
                        devices: _devices,
                        busy: _busy,
                        onAdd: _showAddStationDialog,
                        onEdit: _showEditStationDialog,
                        onValidate: _validateStation,
                        onDelete: _deleteStation,
                        onReorder: _reorderStations,
                        onPlay: _chooseDeviceForStation,
                      ),
                      _ => _DevicesTab(
                        devices: _devices,
                        busy: _busy,
                        onAdd: _showAddDeviceDialog,
                        onEdit: _showEditDeviceDialog,
                        onDelete: _deleteDevice,
                        onReorder: _reorderDevices,
                        onRefresh: () => _load(refreshStatuses: true),
                      ),
                    },
                  ],
                ),
              ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() {
            _selectedIndex = index;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.radio_outlined),
            selectedIcon: Icon(Icons.radio),
            label: 'Stations',
          ),
          NavigationDestination(
            icon: Icon(Icons.devices_outlined),
            selectedIcon: Icon(Icons.devices),
            label: 'Devices',
          ),
        ],
      ),
      floatingActionButton: _selectedIndex == 0
          ? null
          : FloatingActionButton(
              tooltip: _selectedIndex == 1 ? 'Add station' : 'Add device',
              onPressed: _busy
                  ? null
                  : _selectedIndex == 1
                  ? _showAddStationDialog
                  : _showAddDeviceDialog,
              child: const Icon(Icons.add),
            ),
    );
  }

  Future<void> _showSettingsDialog() async {
    var useDemo = _api is DemoPiRadioHubApi;
    final controllerApi = _api is PiRadioHubApi
        ? _api
        : PiRadioHubApi.fromEnvironment();
    final urlController = TextEditingController(text: controllerApi.baseUrl);
    final tokenController = TextEditingController(
      text: controllerApi.authToken,
    );
    final result = await showDialog<PiRadioHubApiClient>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Runtime Mode'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.science_outlined),
                        label: Text('Demo'),
                      ),
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.router_outlined),
                        label: Text('Controller'),
                      ),
                    ],
                    selected: {useDemo},
                    onSelectionChanged: (selection) {
                      setDialogState(() {
                        useDemo = selection.first;
                      });
                    },
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: urlController,
                    enabled: !useDemo,
                    decoration: const InputDecoration(
                      labelText: 'Controller URL',
                      hintText: 'http://127.0.0.1:8000/api/v1',
                    ),
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: tokenController,
                    enabled: !useDemo,
                    decoration: const InputDecoration(labelText: 'Auth token'),
                    obscureText: true,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    context,
                    useDemo
                        ? DemoPiRadioHubApi()
                        : PiRadioHubApi(
                            baseUrl: urlController.text,
                            authToken: tokenController.text,
                          ),
                  ),
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );
    if (result == null) {
      return;
    }
    setState(() {
      _api = result;
    });
    await _load(refreshStatuses: true);
  }

  Future<void> _showAddDeviceDialog() async {
    final device = await showDialog<RadioDevice>(
      context: context,
      builder: (context) => const _DeviceDialog(),
    );
    if (device == null) {
      return;
    }
    await _runAction('Device added', () async {
      await _api.createDevice(device);
    });
  }

  Future<void> _showEditDeviceDialog(RadioDevice device) async {
    final updatedDevice = await showDialog<RadioDevice>(
      context: context,
      builder: (context) => _DeviceDialog(device: device),
    );
    if (updatedDevice == null) {
      return;
    }
    await _runAction('Device updated', () async {
      await _api.updateDevice(updatedDevice);
    });
  }

  Future<void> _deleteDevice(RadioDevice device) async {
    final confirmed = await _confirmDelete(
      title: 'Delete ${device.name}?',
      body:
          'This removes the zone from PiRadioHub. It does not change the Raspberry Pi or MPD installation.',
    );
    if (!confirmed) {
      return;
    }
    await _runAction('Device deleted', () => _api.deleteDevice(device.id));
  }

  Future<void> _showAddStationDialog() async {
    final station = await showDialog<Station>(
      context: context,
      builder: (context) => const _StationDialog(),
    );
    if (station == null) {
      return;
    }
    await _runAction('Station added', () async {
      await _api.createStation(station);
    });
  }

  Future<void> _showEditStationDialog(Station station) async {
    final updatedStation = await showDialog<Station>(
      context: context,
      builder: (context) => _StationDialog(station: station),
    );
    if (updatedStation == null) {
      return;
    }
    await _runAction('Station updated', () async {
      await _api.updateStation(updatedStation);
    });
  }

  Future<void> _deleteStation(Station station) async {
    final confirmed = await _confirmDelete(
      title: 'Delete ${station.name}?',
      body:
          'This removes the station from the shared list. Devices currently playing it are not modified until the next command.',
    );
    if (!confirmed) {
      return;
    }
    await _runAction('Station deleted', () => _api.deleteStation(station.id));
  }

  Future<void> _validateStation(Station station) async {
    await _runAction('Station validated', () async {
      final validated = await _api.validateStation(station.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _stations = [
          for (final item in _stations)
            if (item.id == validated.id) validated else item,
        ];
      });
    });
  }

  Future<void> _reorderDevices(List<RadioDevice> reorderedDevices) async {
    final previousDevices = List<RadioDevice>.of(_devices);
    setState(() {
      _devices = reorderedDevices;
      _error = null;
    });
    try {
      await _api.reorderDevices(
        reorderedDevices.map((device) => device.id).toList(),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _devices = previousDevices;
        _error = error.toString();
      });
      _showMessage(error.toString());
    }
  }

  Future<void> _reorderStations(List<Station> reorderedStations) async {
    final previousStations = List<Station>.of(_stations);
    setState(() {
      _stations = reorderedStations;
      _error = null;
    });
    try {
      await _api.reorderStations(
        reorderedStations.map((station) => station.id).toList(),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stations = previousStations;
        _error = error.toString();
      });
      _showMessage(error.toString());
    }
  }

  Future<bool> _confirmDelete({
    required String title,
    required String body,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _chooseStationForDevice(RadioDevice device) async {
    if (_stations.isEmpty) {
      _showMessage('Add a station first');
      return;
    }
    final station = await showModalBottomSheet<Station>(
      context: context,
      showDragHandle: true,
      builder: (context) => _StationPicker(stations: _stations),
    );
    if (station == null) {
      return;
    }
    await _playStationOnDevice(device, station);
  }

  Future<void> _playDevice(RadioDevice device) async {
    if (_stations.isEmpty) {
      _showMessage('Add a station first');
      return;
    }
    final station = _preferredStationForDevice(device);
    if (station == null) {
      await _chooseStationForDevice(device);
      return;
    }
    await _playStationOnDevice(device, station);
  }

  Future<void> _chooseDeviceForStation(Station station) async {
    if (_devices.isEmpty) {
      _showMessage('Add a device first');
      return;
    }
    final device = await showModalBottomSheet<RadioDevice>(
      context: context,
      showDragHandle: true,
      builder: (context) => _DevicePicker(devices: _devices),
    );
    if (device == null) {
      return;
    }
    await _playStationOnDevice(device, station);
  }

  Future<void> _playStationOnDevice(RadioDevice device, Station station) async {
    final previousStationId = _selectedStationByDeviceId[device.id];
    _selectedStationByDeviceId[device.id] = station.id;
    _lastStationByDeviceId[device.id] = station.id;
    await _runDeviceAction(
      device: device,
      action: () =>
          _api.playStation(deviceId: device.id, stationId: station.id),
      optimisticUpdate: (current) => current.copyWith(
        state: RadioDeviceState.playing,
        lastStationId: station.id,
        desiredState: 'playing',
        desiredStationId: station.id,
        currentStation: station.name,
        currentUrl: station.url,
        clearCurrentTitle: true,
        clearError: true,
      ),
      onError: () {
        if (previousStationId == null) {
          _selectedStationByDeviceId.remove(device.id);
        } else {
          _selectedStationByDeviceId[device.id] = previousStationId;
        }
      },
    );
  }

  Station? _preferredStationForDevice(RadioDevice device) {
    final selectedStationId = _selectedStationByDeviceId[device.id];
    if (selectedStationId != null) {
      final station = _stationById(selectedStationId);
      if (station != null) {
        return station;
      }
    }
    final lastStationId = _lastStationByDeviceId[device.id];
    if (lastStationId != null) {
      final station = _stationById(lastStationId);
      if (station != null) {
        _selectedStationByDeviceId[device.id] = station.id;
        return station;
      }
    }
    final deviceLastStationId = device.lastStationId;
    if (deviceLastStationId != null) {
      final station = _stationById(deviceLastStationId);
      if (station != null) {
        _selectedStationByDeviceId[device.id] = station.id;
        _lastStationByDeviceId[device.id] = station.id;
        return station;
      }
    }
    final desiredStationId = device.desiredStationId;
    if (desiredStationId != null) {
      final station = _stationById(desiredStationId);
      if (station != null) {
        _selectedStationByDeviceId[device.id] = station.id;
        _lastStationByDeviceId[device.id] = station.id;
        return station;
      }
    }
    final currentStation = _stationForDevice(_stations, device);
    if (currentStation != null) {
      _selectedStationByDeviceId[device.id] = currentStation.id;
      _lastStationByDeviceId[device.id] = currentStation.id;
      return currentStation;
    }
    if (_stations.length == 1) {
      final station = _stations.first;
      _selectedStationByDeviceId[device.id] = station.id;
      return station;
    }
    return null;
  }

  Station? _stationById(int stationId) {
    for (final station in _stations) {
      if (station.id == stationId) {
        return station;
      }
    }
    return null;
  }

  Future<void> _setDeviceVolume(RadioDevice device, int volume) async {
    await _runDeviceAction(
      device: device,
      action: () => _api.setVolume(deviceId: device.id, volume: volume),
      optimisticUpdate: (current) =>
          current.copyWith(volume: volume, preferredVolume: volume),
    );
  }

  Future<void> _confirmAndRunDeviceCommand(
    RadioDevice device,
    DeviceCommand command,
  ) async {
    final needsConfirmation =
        command == DeviceCommand.restartMpd || command == DeviceCommand.reboot;
    if (needsConfirmation) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_confirmationTitle(device, command)),
          content: Text(_confirmationBody(command)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_commandLabel(command)),
            ),
          ],
        ),
      );
      if (confirmed != true) {
        return;
      }
    }
    await _runDeviceCommand(device, command);
  }

  Future<void> _runDeviceCommand(
    RadioDevice device,
    DeviceCommand command,
  ) async {
    await _runDeviceAction(
      device: device,
      action: () =>
          _api.sendDeviceCommand(deviceId: device.id, command: command),
      optimisticUpdate: (current) => _optimisticCommandDevice(current, command),
    );
  }

  Future<void> _runDeviceAction({
    required RadioDevice device,
    required Future<void> Function() action,
    RadioDevice Function(RadioDevice current)? optimisticUpdate,
    VoidCallback? onError,
  }) async {
    if (_pendingDeviceIds.contains(device.id)) {
      return;
    }
    final previousDevice = _deviceById(device.id) ?? device;
    setState(() {
      _pendingDeviceIds.add(device.id);
      _error = null;
      if (optimisticUpdate != null) {
        _updateDevice(device.id, optimisticUpdate);
      }
    });
    try {
      await action();
      final refreshedDevice = await _api.refreshDevice(device.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _replaceDevice(refreshedDevice);
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
        _replaceDevice(previousDevice);
      });
      onError?.call();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) {
        setState(() {
          _pendingDeviceIds.remove(device.id);
        });
      }
    }
  }

  RadioDevice _optimisticCommandDevice(
    RadioDevice device,
    DeviceCommand command,
  ) {
    return switch (command) {
      DeviceCommand.stop => device.copyWith(
        state: RadioDeviceState.stopped,
        desiredState: 'stopped',
        clearCurrentTitle: true,
        clearError: true,
      ),
      DeviceCommand.pause => device.copyWith(
        state: RadioDeviceState.paused,
        desiredState: 'paused',
      ),
      DeviceCommand.resume => device.copyWith(
        state: RadioDeviceState.playing,
        desiredState: 'playing',
        clearError: true,
      ),
      DeviceCommand.restartStream => device.copyWith(
        state: RadioDeviceState.playing,
        desiredState: 'playing',
        clearError: true,
      ),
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
        clearCurrentTitle: true,
        clearError: true,
      ),
    };
  }

  RadioDevice? _deviceById(int deviceId) {
    for (final device in _devices) {
      if (device.id == deviceId) {
        return device;
      }
    }
    return null;
  }

  void _replaceDevice(RadioDevice replacement) {
    _devices = [
      for (final device in _devices)
        if (device.id == replacement.id) replacement else device,
    ];
    _rememberCurrentStations([replacement]);
  }

  void _updateDevice(
    int deviceId,
    RadioDevice Function(RadioDevice current) update,
  ) {
    _devices = [
      for (final device in _devices)
        if (device.id == deviceId) update(device) else device,
    ];
    _rememberCurrentStations(_devices);
  }

  void _rememberCurrentStations(
    List<RadioDevice> devices, [
    List<Station>? stations,
  ]) {
    final stationList = stations ?? _stations;
    for (final device in devices) {
      final station = _stationForDevice(stationList, device);
      if (station != null) {
        _selectedStationByDeviceId[device.id] = station.id;
        _lastStationByDeviceId[device.id] = station.id;
        continue;
      }
      final lastStationId = device.lastStationId;
      if (lastStationId != null) {
        _selectedStationByDeviceId[device.id] = lastStationId;
        _lastStationByDeviceId[device.id] = lastStationId;
        continue;
      }
      final desiredStationId = device.desiredStationId;
      if (desiredStationId != null) {
        _selectedStationByDeviceId[device.id] = desiredStationId;
        _lastStationByDeviceId[device.id] = desiredStationId;
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

List<T> _moveItem<T>(List<T> items, int oldIndex, int newIndex) {
  final movedItems = List<T>.of(items);
  final targetIndex = newIndex > oldIndex ? newIndex - 1 : newIndex;
  final movedItem = movedItems.removeAt(oldIndex);
  movedItems.insert(targetIndex, movedItem);
  return movedItems;
}

List<Station> _moveFilteredStations(
  List<Station> allStations,
  List<Station> visibleStations,
  int oldIndex,
  int newIndex,
) {
  final movedVisibleStations = _moveItem(visibleStations, oldIndex, newIndex);
  final visibleIds = visibleStations.map((station) => station.id).toSet();
  var visibleIndex = 0;

  return [
    for (final station in allStations)
      if (visibleIds.contains(station.id))
        movedVisibleStations[visibleIndex++]
      else
        station,
  ];
}

Station? _stationForDevice(List<Station> stations, RadioDevice device) {
  final values = [device.currentUrl, device.currentStation];
  for (final value in values) {
    final normalizedValue = value?.trim().toLowerCase();
    if (normalizedValue == null || normalizedValue.isEmpty) {
      continue;
    }
    for (final station in stations) {
      if (station.url.trim().toLowerCase() == normalizedValue ||
          station.name.trim().toLowerCase() == normalizedValue) {
        return station;
      }
    }
  }
  return null;
}

_NowPlaying? _nowPlayingForStation(Station station, List<RadioDevice> devices) {
  for (final device in devices) {
    if (device.state != RadioDeviceState.playing) {
      continue;
    }
    final currentStation = _stationForDevice([station], device);
    if (currentStation == null) {
      continue;
    }
    final title = _cleanNowPlayingTitle(device.currentTitle, station.name);
    if (title != null) {
      return _NowPlaying(deviceName: device.name, title: title);
    }
  }
  return null;
}

String? _cleanNowPlayingTitle(String? title, String stationName) {
  final cleanTitle = title?.trim();
  if (cleanTitle == null || cleanTitle.isEmpty) {
    return null;
  }
  if (cleanTitle.toLowerCase() == stationName.trim().toLowerCase()) {
    return null;
  }
  return cleanTitle;
}

class _NowPlaying {
  const _NowPlaying({required this.deviceName, required this.title});

  final String deviceName;
  final String title;

  String get label => '$deviceName: $title';
}

class _ConnectionBanner extends StatelessWidget {
  const _ConnectionBanner({
    required this.label,
    required this.error,
    required this.busy,
  });

  final String label;
  final String? error;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: error == null
            ? colorScheme.surfaceContainerHighest
            : colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            if (busy)
              const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                error == null ? Icons.link : Icons.error_outline,
                color: error == null
                    ? colorScheme.onSurfaceVariant
                    : colorScheme.onErrorContainer,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                error ?? label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardTab extends StatelessWidget {
  const _DashboardTab({
    required this.devices,
    required this.stations,
    required this.busy,
    required this.pendingDeviceIds,
    required this.selectedStationIds,
    required this.lastStationIds,
    required this.onStopAll,
    required this.onPlay,
    required this.onChangeStation,
    required this.onStop,
    required this.onVolume,
    required this.onCommand,
  });

  final List<RadioDevice> devices;
  final List<Station> stations;
  final bool busy;
  final Set<int> pendingDeviceIds;
  final Map<int, int> selectedStationIds;
  final Map<int, int> lastStationIds;
  final VoidCallback onStopAll;
  final ValueChanged<RadioDevice> onPlay;
  final ValueChanged<RadioDevice> onChangeStation;
  final ValueChanged<RadioDevice> onStop;
  final void Function(RadioDevice device, int volume) onVolume;
  final void Function(RadioDevice, DeviceCommand) onCommand;

  @override
  Widget build(BuildContext context) {
    final onlineCount = devices
        .where((device) => device.state != RadioDeviceState.offline)
        .length;
    final playingCount = devices
        .where((device) => device.state == RadioDeviceState.playing)
        .length;
    final stationNamesById = {
      for (final station in stations) station.id: station.name,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SummaryBar(
          onlineCount: onlineCount,
          playingCount: playingCount,
          stationCount: stations.length,
          onStopAll: busy ? null : onStopAll,
        ),
        const SizedBox(height: 12),
        if (devices.isEmpty)
          const _EmptyState(
            icon: Icons.devices_other,
            title: 'No devices yet',
            body: 'Add a Raspberry Pi agent from the Devices tab.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 760 ? 2 : 1;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: devices.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 316,
                ),
                itemBuilder: (context, index) {
                  final device = devices[index];
                  final selectedStationId = selectedStationIds[device.id];
                  final displayStationId =
                      selectedStationId ??
                      lastStationIds[device.id] ??
                      device.lastStationId ??
                      device.desiredStationId;
                  final selectedStationName = displayStationId == null
                      ? null
                      : stationNamesById[displayStationId];
                  final currentStation = _stationForDevice(stations, device);
                  return _DeviceTile(
                    key: ValueKey(device.id),
                    device: device,
                    stationDisplayName:
                        currentStation?.name ?? selectedStationName,
                    busy: busy || pendingDeviceIds.contains(device.id),
                    onPlay: () => onPlay(device),
                    onChangeStation: () => onChangeStation(device),
                    onStop: () => onStop(device),
                    onVolume: (volume) => onVolume(device, volume),
                    onCommand: (command) => onCommand(device, command),
                  );
                },
              );
            },
          ),
      ],
    );
  }
}

class _SummaryBar extends StatelessWidget {
  const _SummaryBar({
    required this.onlineCount,
    required this.playingCount,
    required this.stationCount,
    required this.onStopAll,
  });

  final int onlineCount;
  final int playingCount;
  final int stationCount;
  final VoidCallback? onStopAll;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.router_outlined, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Zones', style: textTheme.labelLarge),
                  Text(
                    '$onlineCount online, $playingCount playing, $stationCount stations',
                    style: textTheme.titleMedium,
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: onStopAll,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Stop All'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DevicesTab extends StatelessWidget {
  const _DevicesTab({
    required this.devices,
    required this.busy,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    required this.onReorder,
    required this.onRefresh,
  });

  final List<RadioDevice> devices;
  final bool busy;
  final VoidCallback onAdd;
  final ValueChanged<RadioDevice> onEdit;
  final ValueChanged<RadioDevice> onDelete;
  final ValueChanged<List<RadioDevice>> onReorder;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    if (devices.isEmpty) {
      return _EmptyState(
        icon: Icons.devices_other,
        title: 'No devices configured',
        body: 'Add a Raspberry Pi hostname or IP address to start.',
        action: FilledButton.icon(
          onPressed: busy ? null : onAdd,
          icon: const Icon(Icons.add),
          label: const Text('Add Device'),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Text('Devices', style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            IconButton(
              tooltip: 'Refresh status',
              onPressed: busy ? null : onRefresh,
              icon: const Icon(Icons.sync),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: devices.length,
          onReorder: busy
              ? (_, _) {}
              : (oldIndex, newIndex) {
                  onReorder(_moveItem(devices, oldIndex, newIndex));
                },
          itemBuilder: (context, index) {
            final device = devices[index];
            return Padding(
              key: ValueKey('device-${device.id}'),
              padding: const EdgeInsets.only(bottom: 8),
              child: _DeviceListTile(
                device: device,
                busy: busy,
                reorderIndex: index,
                onEdit: () => onEdit(device),
                onDelete: () => onDelete(device),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _StationsTab extends StatefulWidget {
  const _StationsTab({
    required this.stations,
    required this.devices,
    required this.busy,
    required this.onAdd,
    required this.onEdit,
    required this.onValidate,
    required this.onDelete,
    required this.onReorder,
    required this.onPlay,
  });

  final List<Station> stations;
  final List<RadioDevice> devices;
  final bool busy;
  final VoidCallback onAdd;
  final ValueChanged<Station> onEdit;
  final ValueChanged<Station> onValidate;
  final ValueChanged<Station> onDelete;
  final ValueChanged<List<Station>> onReorder;
  final ValueChanged<Station> onPlay;

  @override
  State<_StationsTab> createState() => _StationsTabState();
}

class _StationsTabState extends State<_StationsTab> {
  var _query = '';
  var _favoritesOnly = false;

  @override
  Widget build(BuildContext context) {
    if (widget.stations.isEmpty) {
      return _EmptyState(
        icon: Icons.radio_outlined,
        title: 'No stations configured',
        body: 'Add stream URLs, then play them on any configured zone.',
        action: FilledButton.icon(
          onPressed: widget.busy ? null : widget.onAdd,
          icon: const Icon(Icons.add),
          label: const Text('Add Station'),
        ),
      );
    }

    final filteredStations = widget.stations.where((station) {
      final query = _query.trim().toLowerCase();
      final matchesQuery =
          query.isEmpty ||
          station.name.toLowerCase().contains(query) ||
          station.category.toLowerCase().contains(query) ||
          station.url.toLowerCase().contains(query);
      final matchesFavorite = !_favoritesOnly || station.favorite;
      return matchesQuery && matchesFavorite;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Stations', style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            FilterChip(
              selected: _favoritesOnly,
              avatar: const Icon(Icons.star, size: 18),
              label: const Text('Favorites'),
              onSelected: (selected) {
                setState(() {
                  _favoritesOnly = selected;
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search stations',
          ),
          onChanged: (value) {
            setState(() {
              _query = value;
            });
          },
        ),
        const SizedBox(height: 12),
        if (filteredStations.isEmpty)
          const _EmptyState(
            icon: Icons.search_off,
            title: 'No matches',
            body: 'Adjust search or favorite filter.',
          )
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: filteredStations.length,
            onReorder: widget.busy
                ? (_, _) {}
                : (oldIndex, newIndex) {
                    widget.onReorder(
                      _moveFilteredStations(
                        widget.stations,
                        filteredStations,
                        oldIndex,
                        newIndex,
                      ),
                    );
                  },
            itemBuilder: (context, index) {
              final station = filteredStations[index];
              final nowPlaying = _nowPlayingForStation(station, widget.devices);
              return Padding(
                key: ValueKey('station-${station.id}'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    leading: Icon(
                      station.favorite ? Icons.star : Icons.radio,
                      color: station.favorite
                          ? Colors.amber.shade700
                          : Theme.of(context).colorScheme.primary,
                    ),
                    title: Text(station.name),
                    subtitle: _StationSubtitle(
                      station: station,
                      nowPlaying: nowPlaying,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Play on device',
                          onPressed: widget.busy || widget.devices.isEmpty
                              ? null
                              : () => widget.onPlay(station),
                          icon: const Icon(Icons.play_arrow),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Station actions',
                          enabled: !widget.busy,
                          onSelected: (value) {
                            switch (value) {
                              case 'validate':
                                widget.onValidate(station);
                              case 'edit':
                                widget.onEdit(station);
                              case 'delete':
                                widget.onDelete(station);
                            }
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'validate',
                              child: Text('Validate stream'),
                            ),
                            const PopupMenuItem(
                              value: 'edit',
                              child: Text('Edit'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(
                                'Delete',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                        ReorderableDragStartListener(
                          index: index,
                          enabled: !widget.busy,
                          child: const Tooltip(
                            message: 'Reorder station',
                            child: Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _StationSubtitle extends StatelessWidget {
  const _StationSubtitle({required this.station, required this.nowPlaying});

  final Station station;
  final _NowPlaying? nowPlaying;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final stationDetails = station.category.isEmpty
        ? station.url
        : '${station.category}  ${station.url}';
    final validationLine = _stationValidationLine(station);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          stationDetails,
          maxLines: nowPlaying == null ? 2 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (validationLine != null) ...[
          const SizedBox(height: 3),
          Text(
            validationLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: station.validationStatus == 'ok'
                  ? colorScheme.primary
                  : colorScheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (nowPlaying != null) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.graphic_eq, size: 16, color: colorScheme.primary),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  nowPlaying!.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

String? _stationValidationLine(Station station) {
  final status = station.validationStatus;
  if (status == null || status == 'unchecked') {
    return null;
  }
  final type = station.contentType;
  if (status == 'ok') {
    return type == null ? 'Validated' : 'Validated  $type';
  }
  final message = station.validationMessage;
  return message == null
      ? 'Validation warning'
      : 'Validation warning  $message';
}

enum _DeviceMenuAction {
  changeStation,
  pause,
  resume,
  restartStream,
  restartMpd,
  reboot,
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    super.key,
    required this.device,
    required this.stationDisplayName,
    required this.busy,
    required this.onPlay,
    required this.onChangeStation,
    required this.onStop,
    required this.onVolume,
    required this.onCommand,
  });

  final RadioDevice device;
  final String? stationDisplayName;
  final bool busy;
  final VoidCallback onPlay;
  final VoidCallback onChangeStation;
  final VoidCallback onStop;
  final ValueChanged<int> onVolume;
  final ValueChanged<DeviceCommand> onCommand;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final stationLabel =
        stationDisplayName ??
        device.currentStation ??
        device.errorMessage ??
        'No station';
    final nowPlaying = _cleanNowPlayingTitle(device.currentTitle, stationLabel);
    final healthLine = _deviceHealthLine(device);
    final commandLine = _deviceCommandLine(device);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.speaker_group_outlined, color: colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleLarge,
                  ),
                ),
                _StatusChip(state: device.state),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              stationLabel,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleMedium,
            ),
            if (nowPlaying != null) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.graphic_eq, size: 18, color: colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      nowPlaying,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 4),
            Text(
              '${device.host}:${device.agentPort}  MPD ${device.mpdPort}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall,
            ),
            if (commandLine != null || healthLine != null) ...[
              const SizedBox(height: 3),
              Text(
                commandLine ?? healthLine!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: commandLine == null
                      ? colorScheme.onSurfaceVariant
                      : colorScheme.primary,
                  fontWeight: commandLine == null ? null : FontWeight.w700,
                ),
              ),
            ],
            const Spacer(),
            _VolumeControl(
              volume: device.volume,
              busy: busy,
              onChanged: onVolume,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Spacer(),
                _PlaybackButton(
                  device: device,
                  busy: busy,
                  onPlay: onPlay,
                  onStop: onStop,
                  onResume: () => onCommand(DeviceCommand.resume),
                ),
                PopupMenuButton<_DeviceMenuAction>(
                  tooltip: 'More actions',
                  enabled: !busy,
                  onSelected: (action) {
                    switch (action) {
                      case _DeviceMenuAction.changeStation:
                        onChangeStation();
                      case _DeviceMenuAction.pause:
                        onCommand(DeviceCommand.pause);
                      case _DeviceMenuAction.resume:
                        onCommand(DeviceCommand.resume);
                      case _DeviceMenuAction.restartStream:
                        onCommand(DeviceCommand.restartStream);
                      case _DeviceMenuAction.restartMpd:
                        onCommand(DeviceCommand.restartMpd);
                      case _DeviceMenuAction.reboot:
                        onCommand(DeviceCommand.reboot);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _DeviceMenuAction.changeStation,
                      child: Text('Change station'),
                    ),
                    PopupMenuDivider(),
                    PopupMenuItem(
                      value: _DeviceMenuAction.pause,
                      child: Text('Pause'),
                    ),
                    PopupMenuItem(
                      value: _DeviceMenuAction.resume,
                      child: Text('Resume'),
                    ),
                    PopupMenuItem(
                      value: _DeviceMenuAction.restartStream,
                      child: Text('Restart stream'),
                    ),
                    PopupMenuItem(
                      value: _DeviceMenuAction.restartMpd,
                      child: Text('Restart MPD'),
                    ),
                    PopupMenuItem(
                      value: _DeviceMenuAction.reboot,
                      child: Text('Reboot'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String? _deviceCommandLine(RadioDevice device) {
  final command = device.pendingCommand;
  final id = device.pendingCommandId;
  if (command == null && id == null) {
    return null;
  }
  final label = command == null ? 'command' : command.replaceAll('_', ' ');
  return id == null ? 'Pending $label' : 'Pending $label #$id';
}

String? _deviceHealthLine(RadioDevice device) {
  final parts = <String>[];
  if (device.agentVersion != null) {
    parts.add('Agent ${device.agentVersion}');
  }
  if (device.uptimeSeconds != null) {
    parts.add('Uptime ${_compactDuration(device.uptimeSeconds!)}');
  }
  if (device.diskFreeBytes != null && device.diskTotalBytes != null) {
    parts.add('${_formatBytes(device.diskFreeBytes!)} free');
  }
  if (parts.isEmpty) {
    return null;
  }
  return parts.join('  ');
}

String _compactDuration(int seconds) {
  final days = seconds ~/ 86400;
  if (days > 0) {
    return '${days}d';
  }
  final hours = seconds ~/ 3600;
  if (hours > 0) {
    return '${hours}h';
  }
  final minutes = seconds ~/ 60;
  if (minutes > 0) {
    return '${minutes}m';
  }
  return '${seconds}s';
}

String _formatBytes(int bytes) {
  const gib = 1024 * 1024 * 1024;
  const mib = 1024 * 1024;
  if (bytes >= gib) {
    return '${(bytes / gib).toStringAsFixed(1)} GB';
  }
  if (bytes >= mib) {
    return '${(bytes / mib).toStringAsFixed(0)} MB';
  }
  return '$bytes B';
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.volume,
    required this.busy,
    required this.onChanged,
  });

  final int? volume;
  final bool busy;
  final ValueChanged<int> onChanged;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  double? _draftVolume;

  @override
  void didUpdateWidget(covariant _VolumeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.volume != widget.volume) {
      _draftVolume = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final volume = (_draftVolume ?? (widget.volume ?? 50).toDouble()).round();
    final knownVolume = widget.volume != null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
        child: Column(
          children: [
            Row(
              children: [
                Icon(_volumeIcon(volume), color: colorScheme.primary),
                const SizedBox(width: 8),
                Text('Volume', style: Theme.of(context).textTheme.labelLarge),
                const Spacer(),
                Text(
                  knownVolume ? '$volume%' : '--%',
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 6,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              ),
              child: Slider(
                value: volume.toDouble(),
                min: 0,
                max: 100,
                divisions: 20,
                label: '$volume%',
                onChanged: widget.busy
                    ? null
                    : (value) {
                        setState(() {
                          _draftVolume = value;
                        });
                      },
                onChangeEnd: widget.busy
                    ? null
                    : (value) {
                        widget.onChanged(value.round());
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _volumeIcon(int volume) {
  if (volume == 0) {
    return Icons.volume_off_outlined;
  }
  if (volume < 45) {
    return Icons.volume_down_outlined;
  }
  return Icons.volume_up_outlined;
}

class _PlaybackButton extends StatelessWidget {
  const _PlaybackButton({
    required this.device,
    required this.busy,
    required this.onPlay,
    required this.onStop,
    required this.onResume,
  });

  final RadioDevice device;
  final bool busy;
  final VoidCallback onPlay;
  final VoidCallback onStop;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final action = switch (device.state) {
      RadioDeviceState.playing => (
        label: 'Stop',
        icon: Icons.stop,
        callback: onStop,
      ),
      RadioDeviceState.paused => (
        label: 'Resume',
        icon: Icons.play_arrow,
        callback: onResume,
      ),
      RadioDeviceState.rebooting => (
        label: 'Rebooting',
        icon: Icons.restart_alt,
        callback: null,
      ),
      _ => (label: 'Play', icon: Icons.play_arrow, callback: onPlay),
    };

    return FilledButton.icon(
      onPressed: busy ? null : action.callback,
      icon: busy
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(action.icon),
      label: Text(busy ? 'Working' : action.label),
    );
  }
}

class _DeviceListTile extends StatelessWidget {
  const _DeviceListTile({
    required this.device,
    required this.busy,
    required this.reorderIndex,
    required this.onEdit,
    required this.onDelete,
  });

  final RadioDevice device;
  final bool busy;
  final int reorderIndex;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(
          Icons.memory,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(device.name),
        subtitle: Text(
          '${device.host}:${device.agentPort}  MPD ${device.mpdPort}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StatusChip(state: device.state),
            PopupMenuButton<String>(
              tooltip: 'Device actions',
              enabled: !busy,
              onSelected: (value) {
                switch (value) {
                  case 'edit':
                    onEdit();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(
                  value: 'delete',
                  child: Text(
                    'Delete',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
            ReorderableDragStartListener(
              index: reorderIndex,
              enabled: !busy,
              child: const Tooltip(
                message: 'Reorder device',
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.drag_handle),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.state});

  final RadioDeviceState state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      RadioDeviceState.playing => ('Playing', Colors.green),
      RadioDeviceState.stopped => ('Stopped', Colors.blueGrey),
      RadioDeviceState.paused => ('Paused', Colors.orange),
      RadioDeviceState.mpdError => ('MPD Error', Colors.red),
      RadioDeviceState.agentError => ('Agent Error', Colors.deepOrange),
      RadioDeviceState.offline => ('Offline', Colors.grey),
      RadioDeviceState.rebooting => ('Rebooting', Colors.indigo),
      RadioDeviceState.unknown => ('Unknown', Colors.blueGrey),
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class _DeviceDialog extends StatefulWidget {
  const _DeviceDialog({this.device});

  final RadioDevice? device;

  @override
  State<_DeviceDialog> createState() => _DeviceDialogState();
}

class _DeviceDialogState extends State<_DeviceDialog> {
  final _name = TextEditingController();
  final _host = TextEditingController();
  final _agentPort = TextEditingController(text: '8081');
  final _mpdPort = TextEditingController(text: '6600');

  @override
  void initState() {
    super.initState();
    final device = widget.device;
    if (device != null) {
      _name.text = device.name;
      _host.text = device.host;
      _agentPort.text = device.agentPort.toString();
      _mpdPort.text = device.mpdPort.toString();
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _agentPort.dispose();
    _mpdPort.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.device == null ? 'Add Device' : 'Edit Device'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Device name'),
              textInputAction: TextInputAction.next,
            ),
            TextField(
              controller: _host,
              decoration: const InputDecoration(labelText: 'Host / IP address'),
              textInputAction: TextInputAction.next,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _agentPort,
                    decoration: const InputDecoration(labelText: 'Agent port'),
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _mpdPort,
                    decoration: const InputDecoration(labelText: 'MPD port'),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.device == null ? 'Add' : 'Save'),
        ),
      ],
    );
  }

  void _submit() {
    final name = _name.text.trim();
    final host = _host.text.trim();
    if (name.isEmpty || host.isEmpty) {
      return;
    }
    Navigator.pop(
      context,
      RadioDevice(
        id: widget.device?.id ?? 0,
        name: name,
        host: host,
        agentPort: int.tryParse(_agentPort.text) ?? 8081,
        mpdPort: int.tryParse(_mpdPort.text) ?? 6600,
        state: widget.device?.state ?? RadioDeviceState.unknown,
        currentStation: widget.device?.currentStation,
        volume: widget.device?.volume,
        errorMessage: widget.device?.errorMessage,
      ),
    );
  }
}

class _StationDialog extends StatefulWidget {
  const _StationDialog({this.station});

  final Station? station;

  @override
  State<_StationDialog> createState() => _StationDialogState();
}

class _StationDialogState extends State<_StationDialog> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _category = TextEditingController();
  var _favorite = false;

  @override
  void initState() {
    super.initState();
    final station = widget.station;
    if (station != null) {
      _name.text = station.name;
      _url.text = station.url;
      _category.text = station.category;
      _favorite = station.favorite;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _category.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.station == null ? 'Add Station' : 'Edit Station'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Station name'),
              textInputAction: TextInputAction.next,
            ),
            TextField(
              controller: _url,
              decoration: const InputDecoration(labelText: 'Stream URL'),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
            ),
            TextField(
              controller: _category,
              decoration: const InputDecoration(labelText: 'Category'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Favorite'),
              value: _favorite,
              onChanged: (value) {
                setState(() {
                  _favorite = value;
                });
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.station == null ? 'Add' : 'Save'),
        ),
      ],
    );
  }

  void _submit() {
    final name = _name.text.trim();
    final url = _url.text.trim();
    if (name.isEmpty || url.isEmpty) {
      return;
    }
    Navigator.pop(
      context,
      Station(
        id: widget.station?.id ?? 0,
        name: name,
        url: url,
        category: _category.text.trim(),
        favorite: _favorite,
      ),
    );
  }
}

class _StationPicker extends StatelessWidget {
  const _StationPicker({required this.stations});

  final List<Station> stations;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final station in stations)
            ListTile(
              leading: const Icon(Icons.radio),
              title: Text(station.name),
              subtitle: Text(station.category),
              onTap: () => Navigator.pop(context, station),
            ),
        ],
      ),
    );
  }
}

class _DevicePicker extends StatelessWidget {
  const _DevicePicker({required this.devices});

  final List<RadioDevice> devices;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final device in devices)
            ListTile(
              leading: const Icon(Icons.speaker_group_outlined),
              title: Text(device.name),
              subtitle: Text('${device.host}:${device.agentPort}'),
              onTap: () => Navigator.pop(context, device),
            ),
        ],
      ),
    );
  }
}

String _commandLabel(DeviceCommand command) {
  return switch (command) {
    DeviceCommand.stop => 'Stop',
    DeviceCommand.pause => 'Pause',
    DeviceCommand.resume => 'Resume',
    DeviceCommand.restartStream => 'Restart Stream',
    DeviceCommand.restartMpd => 'Restart MPD',
    DeviceCommand.reboot => 'Reboot',
  };
}

String _confirmationTitle(RadioDevice device, DeviceCommand command) {
  return switch (command) {
    DeviceCommand.restartMpd => 'Restart MPD on ${device.name}?',
    DeviceCommand.reboot => 'Reboot ${device.name}?',
    _ => _commandLabel(command),
  };
}

String _confirmationBody(DeviceCommand command) {
  return switch (command) {
    DeviceCommand.restartMpd =>
      'This will stop and restart the MPD service. Current playback will be interrupted.',
    DeviceCommand.reboot =>
      'The Raspberry Pi will temporarily go offline. Use this only when MPD restart does not solve the problem.',
    _ => '',
  };
}

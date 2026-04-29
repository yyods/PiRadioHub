enum RadioDeviceState {
  playing,
  stopped,
  paused,
  mpdError,
  agentError,
  offline,
  rebooting,
  unknown,
}

class RadioDevice {
  const RadioDevice({
    required this.id,
    required this.name,
    required this.host,
    required this.agentPort,
    required this.mpdPort,
    required this.state,
    this.lastStationId,
    this.desiredState,
    this.desiredStationId,
    this.preferredVolume,
    this.currentStation,
    this.currentUrl,
    this.currentTitle,
    this.volume,
    this.agentVersion,
    this.agentHostname,
    this.uptimeSeconds,
    this.diskFreeBytes,
    this.diskTotalBytes,
    this.pendingCommandId,
    this.pendingCommand,
    this.errorMessage,
  });

  final int id;
  final String name;
  final String host;
  final int agentPort;
  final int mpdPort;
  final RadioDeviceState state;
  final int? lastStationId;
  final String? desiredState;
  final int? desiredStationId;
  final int? preferredVolume;
  final String? currentStation;
  final String? currentUrl;
  final String? currentTitle;
  final int? volume;
  final String? agentVersion;
  final String? agentHostname;
  final int? uptimeSeconds;
  final int? diskFreeBytes;
  final int? diskTotalBytes;
  final int? pendingCommandId;
  final String? pendingCommand;
  final String? errorMessage;

  factory RadioDevice.fromJson(Map<String, dynamic> json) {
    final error = json['error_message'] as String?;
    return RadioDevice(
      id: json['id'] as int,
      name: json['name'] as String,
      host: json['host'] as String,
      agentPort: json['agent_port'] as int? ?? 8081,
      mpdPort: json['mpd_port'] as int? ?? 6600,
      state: _stateFromJson(json['status'] as String?, error),
      lastStationId: _intFromJson(json['last_station_id']),
      desiredState: _blankToNull(json['desired_state'] as String?),
      desiredStationId: _intFromJson(json['desired_station_id']),
      preferredVolume: _intFromJson(json['preferred_volume']),
      currentStation: _blankToNull(json['current_station'] as String?),
      currentUrl: _blankToNull(json['current_url'] as String?),
      currentTitle: _blankToNull(json['current_title'] as String?),
      volume: _intFromJson(json['volume']),
      agentVersion: _blankToNull(json['agent_version'] as String?),
      agentHostname: _blankToNull(json['agent_hostname'] as String?),
      uptimeSeconds: _intFromJson(json['uptime_seconds']),
      diskFreeBytes: _intFromJson(json['disk_free_bytes']),
      diskTotalBytes: _intFromJson(json['disk_total_bytes']),
      pendingCommandId: _intFromJson(json['pending_command_id']),
      pendingCommand: _blankToNull(json['pending_command'] as String?),
      errorMessage: _blankToNull(error),
    );
  }

  bool get needsRecovery =>
      state == RadioDeviceState.mpdError ||
      state == RadioDeviceState.agentError ||
      state == RadioDeviceState.offline;

  String get stateLabel => switch (state) {
    RadioDeviceState.playing => 'Playing',
    RadioDeviceState.stopped => 'Stopped',
    RadioDeviceState.paused => 'Paused',
    RadioDeviceState.mpdError => 'MPD Error',
    RadioDeviceState.agentError => 'Agent Error',
    RadioDeviceState.offline => 'Offline',
    RadioDeviceState.rebooting => 'Rebooting',
    RadioDeviceState.unknown => 'Unknown',
  };

  Map<String, dynamic> toCreateJson() {
    return {
      'name': name,
      'host': host,
      'agent_port': agentPort,
      'mpd_port': mpdPort,
    };
  }

  RadioDevice copyWith({
    int? id,
    String? name,
    String? host,
    int? agentPort,
    int? mpdPort,
    RadioDeviceState? state,
    int? lastStationId,
    String? desiredState,
    int? desiredStationId,
    int? preferredVolume,
    String? currentStation,
    String? currentUrl,
    String? currentTitle,
    int? volume,
    String? agentVersion,
    String? agentHostname,
    int? uptimeSeconds,
    int? diskFreeBytes,
    int? diskTotalBytes,
    int? pendingCommandId,
    String? pendingCommand,
    String? errorMessage,
    bool clearCurrentStation = false,
    bool clearCurrentUrl = false,
    bool clearCurrentTitle = false,
    bool clearLastStationId = false,
    bool clearDesiredStationId = false,
    bool clearPendingCommand = false,
    bool clearError = false,
  }) {
    return RadioDevice(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      agentPort: agentPort ?? this.agentPort,
      mpdPort: mpdPort ?? this.mpdPort,
      state: state ?? this.state,
      lastStationId: clearLastStationId
          ? null
          : lastStationId ?? this.lastStationId,
      desiredState: desiredState ?? this.desiredState,
      desiredStationId: clearDesiredStationId
          ? null
          : desiredStationId ?? this.desiredStationId,
      preferredVolume: preferredVolume ?? this.preferredVolume,
      currentStation: clearCurrentStation
          ? null
          : currentStation ?? this.currentStation,
      currentUrl: clearCurrentUrl ? null : currentUrl ?? this.currentUrl,
      currentTitle: clearCurrentTitle
          ? null
          : currentTitle ?? this.currentTitle,
      volume: volume ?? this.volume,
      agentVersion: agentVersion ?? this.agentVersion,
      agentHostname: agentHostname ?? this.agentHostname,
      uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
      diskFreeBytes: diskFreeBytes ?? this.diskFreeBytes,
      diskTotalBytes: diskTotalBytes ?? this.diskTotalBytes,
      pendingCommandId: clearPendingCommand
          ? null
          : pendingCommandId ?? this.pendingCommandId,
      pendingCommand: clearPendingCommand
          ? null
          : pendingCommand ?? this.pendingCommand,
      errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    );
  }
}

RadioDeviceState _stateFromJson(String? raw, String? errorMessage) {
  if (errorMessage != null && errorMessage.isNotEmpty) {
    return RadioDeviceState.agentError;
  }
  return switch (raw?.toLowerCase()) {
    'play' || 'playing' => RadioDeviceState.playing,
    'pause' || 'paused' => RadioDeviceState.paused,
    'stop' || 'stopped' => RadioDeviceState.stopped,
    'mpd_error' || 'mpd error' || 'error' => RadioDeviceState.mpdError,
    'agent_error' || 'agent error' => RadioDeviceState.agentError,
    'offline' => RadioDeviceState.offline,
    'rebooting' => RadioDeviceState.rebooting,
    _ => RadioDeviceState.unknown,
  };
}

String? _blankToNull(String? value) {
  if (value == null || value.trim().isEmpty) {
    return null;
  }
  return value;
}

int? _intFromJson(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return null;
}

class Station {
  const Station({
    required this.id,
    required this.name,
    required this.url,
    required this.category,
    required this.favorite,
    this.validationStatus,
    this.validationMessage,
    this.contentType,
    this.lastChecked,
  });

  final int id;
  final String name;
  final String url;
  final String category;
  final bool favorite;
  final String? validationStatus;
  final String? validationMessage;
  final String? contentType;
  final String? lastChecked;

  factory Station.fromJson(Map<String, dynamic> json) {
    return Station(
      id: json['id'] as int,
      name: json['name'] as String,
      url: json['url'] as String,
      category: json['category'] as String? ?? '',
      favorite: json['favorite'] as bool? ?? false,
      validationStatus: _blankToNull(json['validation_status'] as String?),
      validationMessage: _blankToNull(json['validation_message'] as String?),
      contentType: _blankToNull(json['content_type'] as String?),
      lastChecked: _blankToNull(json['last_checked'] as String?),
    );
  }

  Map<String, dynamic> toCreateJson() {
    return {
      'name': name,
      'url': url,
      'category': category,
      'favorite': favorite,
    };
  }

  Station copyWith({
    int? id,
    String? name,
    String? url,
    String? category,
    bool? favorite,
    String? validationStatus,
    String? validationMessage,
    String? contentType,
    String? lastChecked,
  }) {
    return Station(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      category: category ?? this.category,
      favorite: favorite ?? this.favorite,
      validationStatus: validationStatus ?? this.validationStatus,
      validationMessage: validationMessage ?? this.validationMessage,
      contentType: contentType ?? this.contentType,
      lastChecked: lastChecked ?? this.lastChecked,
    );
  }
}

String? _blankToNull(String? value) {
  if (value == null || value.trim().isEmpty) {
    return null;
  }
  return value;
}

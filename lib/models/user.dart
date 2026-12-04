class User {
  final String name;
  final String email;
  final String phone;
  final String address;
  final String city;
  final String pinCode;
  final String location;
  final String avatarUrl;
  final DateTime? createdAt;

  Map<String, Object?> toJson() => {
    'name': name,
    'email': email,
    'phone': phone,
    'address': address,
    'city': city,
    'pinCode': pinCode,
    'location': location,
    'avatarUrl': avatarUrl,
    if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
  };

  factory User.fromJson(Map<String, Object?> json) {
    final address = json['address']?.toString() ?? '';
    final city = json['city']?.toString() ?? '';
    final pinCode = json['pinCode']?.toString() ?? '';
    final location =
        json['location']?.toString() ??
        [
          address,
          city,
          pinCode,
        ].where((part) => part.trim().isNotEmpty).join(', ');
    return User(
      name: json['name']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      address: address,
      city: city,
      pinCode: pinCode,
      location: location,
      avatarUrl: json['avatarUrl']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? ''),
    );
  }

  const User({
    required this.name,
    required this.email,
    required this.phone,
    required this.location,
    this.address = '',
    this.city = '',
    this.pinCode = '',
    this.avatarUrl = '',
    this.createdAt,
  });

  static const User defaultUser = User(
    name: '',
    email: '',
    phone: '',
    location: '',
  );

  User copyWith({
    String? name,
    String? email,
    String? phone,
    String? address,
    String? city,
    String? pinCode,
    String? location,
    String? avatarUrl,
    DateTime? createdAt,
  }) {
    return User(
      name: name ?? this.name,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      city: city ?? this.city,
      pinCode: pinCode ?? this.pinCode,
      location: location ?? this.location,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

class CustomCharacter {
  final int id;
  final String userId;
  final String name;
  final String gender;
  final String avatarUrl;
  final String? personality;
  final String? openingLine;
  final String? dialogSetting;
  final String? events;
  final String? userSelfSetting;
  final int closeness;
  final DateTime createdAt;
  final DateTime updatedAt;

  CustomCharacter({
    required this.id,
    required this.userId,
    required this.name,
    required this.gender,
    required this.avatarUrl,
    this.personality,
    this.openingLine,
    this.dialogSetting,
    this.events,
    this.userSelfSetting,
    required this.closeness,
    required this.createdAt,
    required this.updatedAt,
  });

  factory CustomCharacter.fromJson(Map<String, dynamic> json) {
    return CustomCharacter(
      id: json['id'] ?? 0,
      userId: json['user_id'] ?? '',
      name: json['name'] ?? '',
      gender: json['gender'] ?? '未知',
      avatarUrl: json['avatar_url'] ?? '',
      personality: json['personality'],
      openingLine: json['opening_line'],
      dialogSetting: json['dialog_setting'],
      events: json['events'],
      userSelfSetting: json['user_self_setting'],
      closeness: json['closeness'] ?? 0,
      createdAt: DateTime.parse(json['created_at']),
      updatedAt: DateTime.parse(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'name': name,
      'gender': gender,
      'avatar_url': avatarUrl,
      'personality': personality,
      'opening_line': openingLine,
      'dialog_setting': dialogSetting,
      'events': events,
      'user_self_setting': userSelfSetting,
      'closeness': closeness,
    };
  }
}

class ChatLogCustom {
  final int id;
  final int charId;
  final String sender;
  final String message;
  final DateTime createTime;

  ChatLogCustom({
    required this.id,
    required this.charId,
    required this.sender,
    required this.message,
    required this.createTime,
  });

  factory ChatLogCustom.fromJson(Map<String, dynamic> json) {
    return ChatLogCustom(
      id: json['id'] ?? 0,
      charId: json['char_id'] ?? 0,
      sender: json['sender'] ?? '',
      message: json['message'] ?? '',
      createTime: DateTime.parse(json['create_time']),
    );
  }
}

class CharacterEvent {
  final int id;
  final int charId;
  final String title;
  final String desc;
  final DateTime createdAt;

  CharacterEvent({
    required this.id,
    required this.charId,
    required this.title,
    required this.desc,
    required this.createdAt,
  });

  factory CharacterEvent.fromJson(Map<String, dynamic> json) {
    return CharacterEvent(
      id: json['id'] ?? 0,
      charId: json['char_id'] ?? 0,
      title: json['title'] ?? '',
      desc: json['desc'] ?? '',
      createdAt: DateTime.parse(json['created_at']),
    );
  }
}

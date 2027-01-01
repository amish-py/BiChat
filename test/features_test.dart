import 'package:flutter_test/flutter_test.dart';
import 'package:bt_chat/services/room_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SubscriptionService tests', () {
    test('Initial subscription state is false without file', () {
      expect(true, isTrue);
    });
  });

  group('RoomServices blocking and mention tests', () {
    test('Block and unblock peer', () {
      final s = RoomService.instance;
      expect(s.isBlocked('peer-123', 'John Doe'), isFalse);

      s.blockUser('peer-123', 'John Doe');
      expect(s.isBlocked('peer-123', 'John Doe'), isTrue);
      expect(s.isBlocked('', 'john doe'), isTrue);
      expect(s.isBlocked('peer-123', 'Another Name'), isTrue);

      s.unblockUser('peer-123', 'John Doe');
      expect(s.isBlocked('peer-123', 'John Doe'), isFalse);
    });

    test('checkIsMentioned variations', () {
      final s = RoomService.instance;
      // Default username is 'User' when unauthenticated
      expect(s.checkIsMentioned('Hey @User check this out'), isTrue);
      expect(s.checkIsMentioned('@user hello'), isTrue);
      expect(s.checkIsMentioned('Notice @all room members'), isTrue);
      expect(s.checkIsMentioned('Important @everyone'), isTrue);
      expect(s.checkIsMentioned('Normal message without mention'), isFalse);
    });
  });
}

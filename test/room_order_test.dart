import 'package:flutter_test/flutter_test.dart';
import 'package:authenticav/modules/operate_module.dart';

void main() {
  test('rooms sort A-Z, numbers by value, no-room last', () {
    final rooms = [
      'Unassigned',
      'Room 10',
      'kitchen',
      'Room 2',
      'Boardroom',
      'Lobby',
    ]..sort(compareRoomNames);
    expect(rooms, [
      'Boardroom',
      'kitchen',
      'Lobby',
      'Room 2',
      'Room 10',
      'Unassigned',
    ]);
  });
}

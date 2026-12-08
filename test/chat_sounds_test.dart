import 'package:drivelife/screens/chat/message_grouping.dart';
import 'package:flutter_test/flutter_test.dart';

/// When a thread makes a noise.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// The realtime subscription re-fetches the WHOLE conversation on every
/// change rather than handing over the row that changed, so there is no
/// "a message arrived" event to listen for. A reaction, a read receipt,
/// a delete, your own message landing and somebody else's reply all
/// arrive looking identical.
///
/// So the chime is decided by a diff, and the ways a diff goes wrong
/// are all ways that make an app unpleasant rather than broken: a
/// chime for your own message coming back, a chime for a reaction
/// somebody put on a message from last week, a burst of chimes when a
/// thread is opened. None of those would fail a build.
class _Msg {
  const _Msg(this.id, this.sender);

  final String id;
  final String sender;
}

void main() {
  const me = 'me';

  bool check(List<_Msg> before, List<_Msg> after) => hasNewIncoming<_Msg>(
    before: before,
    after: after,
    myUserId: me,
    idOf: (m) => m.id,
    senderOf: (m) => m.sender,
  );

  test('a reply from somebody else is a noise', () {
    expect(
      check(const [_Msg('1', me)], const [_Msg('1', me), _Msg('2', 'them')]),
      isTrue,
    );
  });

  test('my own message coming back from the server is not', () {
    // The send already made a noise. Hearing it again when the server
    // echo lands reads as the message having been sent twice.
    expect(
      check(
        const [_Msg('1', 'them')],
        const [_Msg('1', 'them'), _Msg('2', me)],
      ),
      isFalse,
    );
  });

  test('a refresh that brought nothing new is not', () {
    // A reaction, a read receipt and a delete all fire this same
    // stream with the same message list.
    expect(
      check(
        const [_Msg('1', 'them'), _Msg('2', me)],
        const [_Msg('1', 'them'), _Msg('2', me)],
      ),
      isFalse,
    );
  });

  test('a message disappearing is not', () {
    // Somebody deleted theirs. The list changed and nothing arrived.
    expect(
      check(
        const [_Msg('1', 'them'), _Msg('2', 'them')],
        const [_Msg('1', 'them')],
      ),
      isFalse,
    );
  });

  test('one noise for several arriving at once', () {
    // Three messages in one refresh is one event, not three. A burst
    // of overlapping chimes is the thing people turn sounds off over.
    //
    // The caller plays one sound per true, so this is the guarantee.
    expect(
      check(
        const [_Msg('1', me)],
        const [
          _Msg('1', me),
          _Msg('2', 'them'),
          _Msg('3', 'them'),
          _Msg('4', 'them'),
        ],
      ),
      isTrue,
    );
  });

  test(
    'an empty before means everything is new, which is the caller\'s job',
    () {
      // Deliberately true. Opening a thread must not chime once per
      // unread message, and the way that is prevented is that the first
      // list is loaded into _messages BEFORE the subscription starts -
      // so `before` is never empty at the point this is asked.
      //
      // Pinned so that if anybody ever calls this from a cold start,
      // this test says what they have to do about it.
      expect(check(const [], const [_Msg('1', 'them')]), isTrue);
    },
  );

  test('a group message from any other member is a noise', () {
    // Only MY id is excluded, not "the other person" - a group thread
    // has several, and matching a single other sender would silence
    // everybody but one of them.
    expect(
      check(
        const [_Msg('1', me)],
        const [_Msg('1', me), _Msg('2', 'someone-else-entirely')],
      ),
      isTrue,
    );
  });

  test('a sender id in a different case is a different person', () {
    // Exact comparison, as everything else in this screen does. A
    // loose match here would silence a real message from somebody
    // whose id happened to differ only in case.
    expect(
      check(const [_Msg('1', me)], const [_Msg('1', me), _Msg('2', 'ME')]),
      isTrue,
    );
  });
}

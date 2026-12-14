import 'package:flutter_test/flutter_test.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_observation.dart';
import 'package:sign_language_translator/features/signs_to_speech/landmarks/hand_slot_resolver.dart';

import 'hand_fixtures.dart';

void main() {
  HandExtraction resolve(
    HandSlotResolver resolver,
    List<HandObservation> hands,
  ) {
    return resolver.resolve(hands, imageWidth: 640, imageHeight: 480);
  }

  HandObservation? slotOf(HandExtraction extraction, HandSide side) {
    for (final hand in extraction.hands) {
      if (hand.side == side) return hand;
    }
    return null;
  }

  group('slot identity', () {
    test('comes from handedness, not detection order', () {
      final resolver = HandSlotResolver();
      final left = handFixtureObservation(side: HandSide.left, translateX: 0.2);
      final right = handFixtureObservation(
        side: HandSide.right,
        translateX: 0.8,
      );

      // Detector lists the right hand first; slots must not follow order.
      final resolved = resolve(resolver, <HandObservation>[right, left]);

      expect(resolved.hands, hasLength(2));
      expect(slotOf(resolved, HandSide.left)?.wristX, closeTo(0.2, 1e-6));
      expect(slotOf(resolved, HandSide.right)?.wristX, closeTo(0.8, 1e-6));
    });

    test('survives a one-frame dropout without swapping sides', () {
      final resolver = HandSlotResolver();
      final leftAt02 = handFixtureObservation(
        side: HandSide.left,
        translateX: 0.2,
      );
      final rightAt08 = handFixtureObservation(
        side: HandSide.right,
        translateX: 0.8,
      );
      final leftAt025 = handFixtureObservation(
        side: HandSide.left,
        translateX: 0.25,
      );
      final rightAt085 = handFixtureObservation(
        side: HandSide.right,
        translateX: 0.85,
      );

      final first = resolve(resolver, <HandObservation>[leftAt02, rightAt08]);
      expect(first.hands, hasLength(2));

      // The right hand is momentarily lost. The left slot must not migrate,
      // and the right slot must be reported absent rather than filled.
      final dropped = resolve(resolver, <HandObservation>[leftAt02]);
      expect(dropped.hands, hasLength(1));
      expect(slotOf(dropped, HandSide.left), isNotNull);
      expect(slotOf(dropped, HandSide.right), isNull);

      // Both return, in the opposite order for good measure.
      final back = resolve(resolver, <HandObservation>[rightAt085, leftAt025]);
      expect(slotOf(back, HandSide.left)?.wristX, closeTo(0.25, 1e-6));
      expect(slotOf(back, HandSide.right)?.wristX, closeTo(0.85, 1e-6));
    });

    test('never emits two hands into one slot', () {
      final resolver = HandSlotResolver();
      final resolved = resolve(resolver, <HandObservation>[
        handFixtureObservation(side: HandSide.right, translateX: 0.2),
        handFixtureObservation(side: HandSide.right, translateX: 0.8),
        handFixtureObservation(side: HandSide.right, translateX: 0.5),
      ]);

      expect(resolved.hands, hasLength(1));
      expect(slotOf(resolved, HandSide.left), isNull);
      expect(slotOf(resolved, HandSide.right), isNotNull);
    });
  });

  group('duplicate handedness', () {
    test('keeps the claim nearest the remembered wrist', () {
      final resolver = HandSlotResolver();
      final near = handFixtureObservation(
        side: HandSide.right,
        translateX: 0.22,
      );
      final far = handFixtureObservation(side: HandSide.right, translateX: 0.8);

      // Seed the slot at 0.2.
      resolve(resolver, <HandObservation>[
        handFixtureObservation(side: HandSide.right, translateX: 0.2),
      ]);

      final duplicate = resolve(resolver, <HandObservation>[
        far,
        near,
        handFixtureObservation(side: HandSide.right, translateX: 0.4),
      ]);

      expect(duplicate.hands, hasLength(1));
      expect(slotOf(duplicate, HandSide.right)?.wristX, closeTo(0.22, 1e-6));
    });

    test('falls back to the highest score when nothing is remembered', () {
      final resolver = HandSlotResolver();
      final low = handFixtureObservation(
        side: HandSide.left,
        translateX: 0.1,
        score: 0.3,
      );
      final high = handFixtureObservation(
        side: HandSide.left,
        translateX: 0.7,
        score: 0.95,
      );

      final resolved = resolve(resolver, <HandObservation>[low, high]);

      expect(resolved.hands, hasLength(1));
      expect(slotOf(resolved, HandSide.left)?.wristX, closeTo(0.7, 1e-6));
    });

    test('is deterministic for identical input', () {
      HandObservation pick() {
        final resolver = HandSlotResolver();
        final resolved = resolve(resolver, <HandObservation>[
          handFixtureObservation(side: HandSide.left, translateX: 0.4),
          handFixtureObservation(side: HandSide.left, translateX: 0.9),
        ]);
        return resolved.hands.single;
      }

      expect(pick().wristX, pick().wristX);
    });
  });

  group('bookkeeping', () {
    test('keeps the image size for the overlay even with no hands', () {
      final resolved = resolve(HandSlotResolver(), const <HandObservation>[]);

      expect(resolved.hands, isEmpty);
      expect(resolved.imageWidth, 640);
      expect(resolved.imageHeight, 480);
      expect(resolved.hasSize, isTrue);
    });

    test('reset forgets remembered wrists', () {
      final resolver = HandSlotResolver();
      resolve(resolver, <HandObservation>[
        handFixtureObservation(side: HandSide.right, translateX: 0.1),
      ]);
      resolver.reset();

      final resolved = resolve(resolver, <HandObservation>[
        handFixtureObservation(
          side: HandSide.right,
          translateX: 0.15,
          score: 0.2,
        ),
        handFixtureObservation(
          side: HandSide.right,
          translateX: 0.9,
          score: 0.99,
        ),
      ]);

      // Without a remembered wrist the score decides, not the stale position.
      expect(resolved.hands.single.wristX, closeTo(0.9, 1e-6));
    });
  });
}

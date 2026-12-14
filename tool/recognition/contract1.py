"""Contract 1 feature construction, shared by every corpus extraction path.

The frozen plan (docs/phaseplan/signs-to-speech.md, section 3) defines the
model vector as 88 float32 values:

    [left_xy(21x2), right_xy(21x2), left_present, right_present, wrist_dx,
     wrist_dy]

Coordinates are upright, unmirrored image XY. Each present hand has its own
wrist subtracted and is divided by its own palm length (wrist -> middle MCP,
clamped to >= 1e-5). Orientation is preserved. The wrist delta is measured
before that normalisation, because per-hand normalisation puts both wrists at
the origin.

Keep this file and tool/recognition/contract1.dart numerically identical; the
Dart live extractor and this offline adapter must produce the same vector or
the trained model is not the model the app runs.
"""

from __future__ import annotations

import math
from typing import Iterable, Sequence

import numpy as np

LANDMARK_COUNT = 21
VALUE_COUNT = 88
LEFT_SLOT = 0
RIGHT_SLOT = LANDMARK_COUNT * 2
LEFT_PRESENT_INDEX = 84
RIGHT_PRESENT_INDEX = 85
WRIST_DX_INDEX = 86
WRIST_DY_INDEX = 87

# Contract 1: a hand whose palm is shorter than this is degenerate and is
# rejected instead of being normalised into a huge, meaningless feature vector.
MIN_PALM_LENGTH = 1e-5

WRIST_INDEX = 0
MIDDLE_MCP_INDEX = 9

LEFT_HAND = "left"
RIGHT_HAND = "right"


class Hand:
    """One detected hand in upright, unmirrored image-normalised coordinates."""

    __slots__ = ("label", "score", "xy")

    def __init__(self, label: str, score: float, xy: np.ndarray) -> None:
        self.label = label
        self.score = float(score)
        self.xy = np.asarray(xy, dtype=np.float64)
        if self.xy.shape != (LANDMARK_COUNT, 2):
            raise ValueError(f"hand xy must be ({LANDMARK_COUNT}, 2), got {self.xy.shape}")


def palm_length(xy: np.ndarray) -> float:
    """Wrist -> middle-MCP distance in image units, before normalisation."""
    delta = xy[MIDDLE_MCP_INDEX] - xy[WRIST_INDEX]
    return float(math.hypot(float(delta[0]), float(delta[1])))


def normalise_hand(xy: np.ndarray, palm: float) -> np.ndarray:
    """Subtract the wrist and divide by this hand's own palm length."""
    return (xy - xy[WRIST_INDEX]) / palm


def _assign_hands(hands: Iterable[Hand]) -> tuple[Hand | None, Hand | None, int, int]:
    """Assigns detections to the left/right slots.

    MediaPipe's handedness label is unreliable when two hands overlap: on this
    corpus it labels both hands with the same side in 2,737 frames (all of P,
    most of M and S). Throwing the second detection away there would erase one
    hand of a two-handed sign, so the higher-scoring hand keeps its claimed
    slot and the leftover fills the unclaimed slot. Only a genuine extra
    detection beyond two hands is dropped.

    Returns ``(left, right, reassigned, duplicate)``. ``reassigned`` counts
    leftovers placed in an unclaimed slot, ``duplicate`` counts extras dropped
    because both slots were already taken.
    """
    best: dict[str, Hand] = {}
    leftovers: list[Hand] = []
    for hand in hands:
        if hand.label not in (LEFT_HAND, RIGHT_HAND):
            leftovers.append(hand)
            continue
        current = best.get(hand.label)
        if current is None:
            best[hand.label] = hand
        elif hand.score > current.score:
            leftovers.append(current)
            best[hand.label] = hand
        else:
            leftovers.append(hand)

    left = best.get(LEFT_HAND)
    right = best.get(RIGHT_HAND)

    reassigned = 0
    duplicate = 0
    if left is None or right is None:
        leftovers.sort(key=lambda hand: hand.score, reverse=True)
        while leftovers and (left is None or right is None):
            hand = leftovers.pop(0)
            if left is None:
                left = hand
            else:
                right = hand
            reassigned += 1
    duplicate += len(leftovers)
    return left, right, reassigned, duplicate


def contract1_vector(hands: Sequence[Hand]) -> tuple[np.ndarray, bool, bool, int, int, int]:
    """Builds the 88-value Contract 1 vector for one image.

    Returns ``(vector, left_present, right_present, rejected, reassigned,
    duplicate)``. ``rejected`` counts hands dropped by the degenerate-palm rule.
    A missing hand contributes zeros and a 0 mask, and the wrist delta is only
    meaningful when both hands are present, as Contract 1 requires.
    """
    vector = np.zeros(VALUE_COUNT, dtype=np.float64)
    left, right, reassigned, duplicate = _assign_hands(hands)

    rejected = 0
    palms: dict[str, float] = {}
    slots: dict[str, int] = {}
    for label, hand in ((LEFT_HAND, left), (RIGHT_HAND, right)):
        if hand is None:
            continue
        palm = palm_length(hand.xy)
        if not math.isfinite(palm) or palm < MIN_PALM_LENGTH:
            rejected += 1
            continue
        palms[label] = palm
        slots[label] = LEFT_SLOT if label == LEFT_HAND else RIGHT_SLOT
        vector[slots[label] : slots[label] + LANDMARK_COUNT * 2] = normalise_hand(
            hand.xy, palm
        ).reshape(-1)

    left_present = LEFT_HAND in slots
    right_present = RIGHT_HAND in slots
    vector[LEFT_PRESENT_INDEX] = 1.0 if left_present else 0.0
    vector[RIGHT_PRESENT_INDEX] = 1.0 if right_present else 0.0

    if left_present and right_present:
        mean_palm = (palms[LEFT_HAND] + palms[RIGHT_HAND]) / 2.0
        delta = (
            right.xy[WRIST_INDEX] - left.xy[WRIST_INDEX]  # type: ignore[union-attr]
        ) / mean_palm
        vector[WRIST_DX_INDEX] = delta[0]
        vector[WRIST_DY_INDEX] = delta[1]

    return (
        vector.astype(np.float32),
        left_present,
        right_present,
        rejected,
        reassigned,
        duplicate,
    )


def mirror_and_swap(vector: np.ndarray) -> np.ndarray:
    """Mirror a Contract 1 vector in x and swap handedness.

    A mirrored image exchanges left and right hands, so the correct transform
    swaps the two 42-value blocks, negates every x, and negates `wrist_dx`.
    This is the plan-mandated mirror+handedness augmentation, and it also keeps
    the model honest about extractor left/right conventions.
    """
    mirrored = np.array(vector, dtype=np.float32, copy=True)
    left = vector[LEFT_SLOT : LEFT_SLOT + LANDMARK_COUNT * 2].copy()
    right = vector[RIGHT_SLOT : RIGHT_SLOT + LANDMARK_COUNT * 2].copy()

    mirrored[LEFT_SLOT : LEFT_SLOT + LANDMARK_COUNT * 2] = _mirror_block(right)
    mirrored[RIGHT_SLOT : RIGHT_SLOT + LANDMARK_COUNT * 2] = _mirror_block(left)

    mirrored[LEFT_PRESENT_INDEX] = vector[RIGHT_PRESENT_INDEX]
    mirrored[RIGHT_PRESENT_INDEX] = vector[LEFT_PRESENT_INDEX]
    mirrored[WRIST_DX_INDEX] = -vector[WRIST_DX_INDEX]
    mirrored[WRIST_DY_INDEX] = vector[WRIST_DY_INDEX]
    return mirrored


def _mirror_block(block: np.ndarray) -> np.ndarray:
    """Negates x and re-zeroes the wrist that normalisation had put at origin."""
    out = block.copy()
    out[0::2] = -out[0::2]
    return out


def is_canonical(vector: np.ndarray) -> bool:
    return vector.shape == (VALUE_COUNT,) and bool(
        np.all(np.isfinite(vector))
    )

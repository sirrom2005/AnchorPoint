#!/usr/bin/env python3
"""Synthesises the emergency siren used by AlertService.

The output is a seamlessly loopable two-second sweep: the pitch rises for one
second and falls for the next, so the last sample lines up with the first and
`ReleaseMode.loop` produces no audible seam.

Usage: python3 tool/generate_siren.py
"""

import math
import struct
import wave
from pathlib import Path

SAMPLE_RATE = 22050
DURATION_SECONDS = 2.0
LOW_HZ = 600.0
HIGH_HZ = 1400.0
AMPLITUDE = 0.72
OUTPUT = Path(__file__).resolve().parent.parent / "assets" / "audio" / "siren.wav"


def frequency_at(position: float) -> float:
    """Triangle sweep between LOW_HZ and HIGH_HZ over the loop."""
    ramp = 1.0 - abs(2.0 * position - 1.0)
    return LOW_HZ + (HIGH_HZ - LOW_HZ) * ramp


def main() -> None:
    total_samples = int(SAMPLE_RATE * DURATION_SECONDS)
    phase = 0.0
    frames = bytearray()

    for index in range(total_samples):
        position = index / total_samples
        phase += 2.0 * math.pi * frequency_at(position) / SAMPLE_RATE
        sample = math.sin(phase)

        # Slight tremolo so the tone reads as an alarm rather than a test tone.
        tremolo = 0.85 + 0.15 * math.sin(2.0 * math.pi * 4.0 * position)
        value = int(max(-1.0, min(1.0, sample * tremolo * AMPLITUDE)) * 32767)
        frames += struct.pack("<h", value)

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUTPUT), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SAMPLE_RATE)
        handle.writeframes(bytes(frames))

    print(f"wrote {OUTPUT} ({OUTPUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()

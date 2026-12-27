"""Writes App/Sounds: the notes the app plays when a page cannot be read or looks blank."""
import math
import pathlib
import struct
import wave

RATE = 44100
SOUNDS = {
    # (frequency in Hz, start and length in seconds, volume)
    "PageUnreadable": [(880, 0, 0.22, 0.8), (587, 0.17, 0.42, 0.8)],
    "PageBlank": [(740, 0, 0.3, 0.4)],
}


def sample(notes, time):
    value = 0
    for frequency, start, length, volume in notes:
        at = time - start
        if 0 <= at < length:
            attack = min(1, at / 0.008)
            value += volume * attack * math.exp(-6 * at / length) * min(1, (length - at) / 0.02) * math.sin(2 * math.pi * frequency * at)
    return max(-1, min(1, value))


folder = pathlib.Path(__file__).parent.parent / "App/Sounds"
folder.mkdir(exist_ok=True)
for name, notes in SOUNDS.items():
    end = max(start + length for _, start, length, _ in notes)
    with wave.open(str(folder / f"{name}.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(b"".join(struct.pack("<h", round(32767 * sample(notes, index / RATE))) for index in range(round(end * RATE))))

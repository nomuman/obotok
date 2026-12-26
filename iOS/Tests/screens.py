"""Wait for the disposable simulator to finish its launch and sheet animations."""
import hashlib
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import time


def visible_content(bmp, view):
    # sips produces a bottom-up or top-down BMP. Sample the green channel,
    # leaving out the status bar, home indicator and rounded sheet corners.
    offset = struct.unpack_from("<I", bmp, 10)[0]
    width, signed_height = struct.unpack_from("<ii", bmp, 18)
    channels = struct.unpack_from("<H", bmp, 28)[0] // 8
    assert channels in (3, 4), "Expected an RGB or RGBA screenshot"
    height = abs(signed_height)
    stride = (width * channels + 3) & ~3
    start, end = {
        "record": (52, 88),  # The archive behind it has no text in this band.
        "search": (64, 90),  # Japanese keyboard.
        "capture": (82, 94),  # Simulated shutter and archive thumbnail.
    }.get(view, (13, 47))
    values = bytearray()
    for y in range(height * start // 100, height * end // 100):
        row = height - y - 1 if signed_height > 0 else y
        left = offset + row * stride + width // 24 * channels + 1
        values.extend(bmp[left:left + width * 11 // 12 * channels:channels * 3])
    if view == "capture":
        return sum(values) < len(values) * 100 and sum(v > 140 for v in values) > 10
    # White splash screens, unrendered black frames and spinners are insufficient.
    return sum(values) > len(values) * 130 and sum(v < 145 for v in values) > 24


def collect(phone, bundle, record, output):
    images = {}
    with tempfile.TemporaryDirectory() as temp:
        frame = pathlib.Path(temp) / "frame.png"
        sample = pathlib.Path(temp) / "sample.bmp"
        for route in ("archive", "record/" + record, "search", "due", "family", "capture"):
            view = route.split("/")[0]
            subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", phone, bundle,
                            "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"],
                           env=dict(os.environ, SIMCTL_CHILD_OBOTOK_TEST_ENTRY=route), check=True)
            for attempt in range(6):
                time.sleep(8 if attempt == 0 else 4)
                subprocess.run(["xcrun", "simctl", "io", phone, "screenshot", str(frame)], check=True)
                subprocess.run(["sips", "-z", "1024", "472", "-s", "format", "bmp", str(frame),
                                "--out", str(sample)], stdout=subprocess.DEVNULL, check=True)
                data = sample.read_bytes()
                offset = struct.unpack_from("<I", data, 10)[0]
                size = len(data) - offset
                key = hashlib.sha256(data[offset + size // 9:offset + size * 8 // 9]).digest()
                (pathlib.Path(output) / (view + ".png")).write_bytes(frame.read_bytes())
                if key not in images and visible_content(data, view):
                    images[key] = view
                    break
                print(f"Waiting for {view} to finish rendering", flush=True)
            else:
                raise RuntimeError(f"{view} did not render a distinct screen with visible content")
    print("Six distinct screens captured")


if __name__ == "__main__":
    collect(*sys.argv[1:])

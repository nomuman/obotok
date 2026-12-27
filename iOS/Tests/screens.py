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

    def band(start, end):
        values = bytearray()
        for y in range(height * start // 100, height * end // 100):
            row = height - y - 1 if signed_height > 0 else y
            left = offset + row * stride + width // 24 * channels + 1
            values.extend(bmp[left:left + width * 11 // 12 * channels:channels * 3])
        return values

    def dark_with_controls(values):
        return sum(values) < len(values) * 118 and sum(v > 140 for v in values) > 24

    def light(values):
        return sum(values) > len(values) * 130

    def light_with_text(values):
        return light(values) and sum(v < 145 for v in values) > 24

    if view == "archive":
        return dark_with_controls(band(7, 14)) and light_with_text(band(52, 76))
    if view == "record":
        return dark_with_controls(band(7, 13)) and light_with_text(band(56, 88))
    if view == "search":
        return dark_with_controls(band(7, 15)) and light_with_text(band(19, 36))
    if view == "empty":
        return dark_with_controls(band(7, 24)) and dark_with_controls(band(36, 51)) and light_with_text(band(63, 81))
    if view == "capture":
        return dark_with_controls(band(82, 94)) and dark_with_controls(band(36, 64))
    return light_with_text(band(13, 47)) and light(band(78, 86))


def matches_archive(pixels, archive):
    if not archive or len(pixels) != len(archive):
        return False
    return sum(abs(a - b) for a, b in zip(pixels, archive)) < len(archive) * 0.01


def collect(phone, bundle, record, output):
    routes = ("archive", "record/" + record, "search", "due", "family", "capture", None) if record else (None,)
    images = {}
    archive = None
    with tempfile.TemporaryDirectory() as temp:
        frame = pathlib.Path(temp) / "frame.png"
        sample = pathlib.Path(temp) / "sample.bmp"
        for route in routes:
            view = route.split("/")[0] if route else ("home" if record else "empty")
            env = os.environ.copy()
            env.pop("SIMCTL_CHILD_OBOTOK_TEST_ENTRY", None)
            if route:
                env["SIMCTL_CHILD_OBOTOK_TEST_ENTRY"] = route
            subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", phone, bundle,
                            "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"],
                           env=env, check=True)
            started = time.monotonic()
            time.sleep(8)
            while time.monotonic() - started < 90:
                subprocess.run(["xcrun", "simctl", "io", phone, "screenshot", str(frame)], check=True)
                subprocess.run(["sips", "-z", "1024", "472", "-s", "format", "bmp", str(frame),
                                "--out", str(sample)], stdout=subprocess.DEVNULL, check=True)
                data = sample.read_bytes()
                offset = struct.unpack_from("<I", data, 10)[0]
                size = len(data) - offset
                pixels = data[offset + size // 9:offset + size * 8 // 9]
                key = hashlib.sha256(pixels).digest()
                (pathlib.Path(output) / (view + ".png")).write_bytes(frame.read_bytes())
                if view == "home":
                    if matches_archive(pixels, archive):
                        break
                elif key not in images and visible_content(data, view):
                    if view == "archive":
                        archive = pixels
                    images[key] = view
                    break
                elapsed = time.monotonic() - started
                print(f"Waiting for {view} to finish rendering ({elapsed:.1f}s)", flush=True)
                time.sleep(4)
            else:
                if view == "home":
                    raise RuntimeError("Normal launch with a saved document did not match the archive")
                raise RuntimeError(f"{view} did not render the expected content")
    print("Six routes and normal archive launch verified" if record else "Empty launch showed onboarding before camera access")


if __name__ == "__main__":
    collect(*sys.argv[1:])

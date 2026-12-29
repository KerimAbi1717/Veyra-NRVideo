#!/usr/bin/env python3
"""Reference model of shaders/CaptureDeblock.hlsl and its picture-quality check.

Builds synthetic game-like pictures (dark sky, asphalt, foliage, hair, minimap,
text), compresses them with a real JPEG encoder (4:2:2) to given sizes, turns the
result into NV12 like the MJPEG capture path and measures every region against the
uncompressed picture. No capture card, GPU or user material is involved.

    capture-deblock-model.py [--kb 131 160 225] [--grain 2] [--strength 0.7]

Columns: rms   error against the uncompressed luma, in code values
         gain  share of the original fine detail that is left (1 = all)
         noise fine error that is not attenuated detail
         block error step at 8-pixel borders relative to inside a block (1 = none)

Needs numpy, scipy, Pillow and ffmpeg.
"""
import argparse, io, subprocess
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.ndimage import gaussian_filter

W, H = 1920, 1080
SPATIAL = (1.0, 0.61, 0.135)


# ---- the filter -----------------------------------------------------------
def shift(p, dy, dx):
    h, w = p.shape
    return p[np.clip(np.arange(h) + dy, 0, h - 1)][:, np.clip(np.arange(w) + dx, 0, w - 1)]


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def seams(p, axis, block, limit, gain=0.7):
    q = p if axis == 1 else p.T
    out = np.zeros_like(q)
    e = np.arange(block, q.shape[1], block)
    e = e[e + 2 < q.shape[1]]
    p2, p1, p0, q0, q1, q2 = (q[:, e + k] for k in range(-3, 3))
    raw = q0 - p0
    beyond = raw - 0.5 * ((p0 - p1) + (q1 - q0))
    size = np.minimum(abs(raw), abs(beyond))
    activity = np.maximum.reduce([abs(p0 - p1), abs(p1 - p2), abs(q0 - q1), abs(q1 - q2)])
    step = np.where(raw * beyond > 0, np.sign(raw) * size, 0) * gain
    step = step * (1 - smoothstep(0.5 * limit, limit, size)) * (1 - smoothstep(0.5, 1.25, activity / (size + 0.5)))
    reach = block // 2
    for i in range(reach):
        weight = (reach - i - 0.5) / block
        out[:, e + i] -= step * weight
        out[:, e - 1 - i] += step * weight
    return out if axis == 1 else out.T


def clean_luma(p, strength):
    d = p + seams(p, 1, 8, 9.0) + seams(p, 0, 8, 9.0)
    near = [(y, x, shift(d, y, x)) for y in range(-2, 3) for x in range(-2, 3)]
    contrast = np.maximum.reduce([n for *_, n in near]) - np.minimum.reduce([n for *_, n in near])
    reach = np.minimum(2.2 + 0.10 * np.maximum(contrast - 10, 0), 14.0)
    total = weights = 0
    for y, x, n in near:
        w = SPATIAL[abs(y)] * SPATIAL[abs(x)] * np.exp2(-0.72 * ((n - d) / reach) ** 2)
        total, weights = total + w * (n - d), weights + w
    gx, gy = (shift(d, 0, 1) - shift(d, 0, -1)) / 2, (shift(d, 1, 0) - shift(d, -1, 0)) / 2
    xx = yy = xy = 0
    for y in (-1, 0, 1):
        for x in (-1, 0, 1):
            a, b = shift(gx, y, x), shift(gy, y, x)
            xx, yy, xy = xx + a * a / 9, yy + b * b / 9, xy + a * b / 9
    energy = xx + yy
    coherence = np.sqrt((xx - yy) ** 2 + 4 * xy * xy) / (energy + 0.25)
    structure = smoothstep(0.3, 0.65, coherence) * smoothstep(0.5, 4, energy) * (1 - smoothstep(30, 80, contrast))
    limit = 6 + 0.06 * contrast
    return np.clip(p + strength * np.clip(d - p + total / weights * (1 - structure), -limit, limit), 0, 255)


def clean_chroma(c, strength):
    out = np.empty_like(c)
    for k in (0, 1):
        p = c[..., k]
        d = p + seams(p, 1, 8, 8.0) + seams(p, 0, 4, 8.0)
        total = weights = 0
        for y in (-1, 0, 1):
            for x in (-1, 0, 1):
                n = shift(d, y, x)
                w = np.exp2(-0.72 * ((n - d) / 2.5) ** 2 - 0.7 * (x * x + y * y))
                total, weights = total + w * (n - d), weights + w
        out[..., k] = p + strength * np.clip(d - p + total / weights, -6, 6)
    return np.clip(out, 0, 255)


# ---- synthetic pictures ---------------------------------------------------
REGIONS = {"dark-flat": (20, 300, 40, 1880), "hair": (385, 735, 765, 1175), "faint-hair": (385, 735, 305, 715),
           "minimap": (800, 1010, 60, 380), "text": (855, 940, 1295, 1800), "foliage": (440, 640, 1260, 1600),
           "asphalt": (780, 1050, 500, 1200)}


def fractal(rng, beta):
    spectrum = np.fft.rfft2(rng.standard_normal((H, W)))
    radius = np.hypot(np.fft.fftfreq(H)[:, None], np.fft.rfftfreq(W)[None])
    radius[0, 0] = 1
    n = np.fft.irfft2(spectrum / radius ** beta, s=(H, W))
    return (n - n.mean()) / n.std()


def hair(contrast, w=420, h=360, scale=3):
    im = Image.new("RGB", (w * scale, h * scale), (74, 56, 46))
    draw, rng = ImageDraw.Draw(im), np.random.default_rng(3)
    for _ in range(260):
        x, amp, phase = rng.uniform(-60, w + 20), rng.uniform(5, 40), rng.uniform(0, 6)
        tone = rng.uniform(-30, 46) * contrast
        points = [((x + amp * np.sin(phase + y / 90) + y * 0.12) * scale, y * scale) for y in range(0, h + 6, 6)]
        colour = tuple(int(np.clip(c + tone * k, 0, 255)) for c, k in zip((74, 56, 46), (1, 0.8, 0.65)))
        draw.line(points, fill=colour, width=int(rng.integers(2, 5)))
    return np.asarray(im.resize((w, h), Image.LANCZOS)).astype(float)


def scene():
    rng = np.random.default_rng(7)
    fine, medium, soft = (fractal(rng, b) for b in (1.1, 1.7, 2.2))
    yy, xx = np.mgrid[0:H, 0:W].astype(float)
    img = (16 + 16 * yy / H + 3 * soft)[..., None] * np.array([0.85, 0.95, 1.25])
    ground = yy > 650 + 30 * np.sin(xx / 300)
    img[ground] = ((38 + 5 * fine + 8 * medium)[..., None] * np.array([1.02, 1, 0.95]))[ground]
    leaves = (xx > 1200) & (xx < 1800) & (yy > 380) & (yy < 700)
    img[leaves] = ((60 + 22 * fine + 10 * medium)[..., None] * np.array([0.7, 1.1, 0.5]))[leaves]
    for x in range(100, 1920, 500):
        img += (np.exp(-((xx - x) ** 2 + (yy - 480) ** 2) / 3600.0) * 70)[..., None] * np.array([1.1, 0.95, 0.7])
    img[380:740, 760:1180], img[380:740, 300:720] = hair(1.0), hair(0.3)
    return img


def hud(img):
    im = Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8))
    draw, rng = ImageDraw.Draw(im), np.random.default_rng(5)
    draw.rectangle((60, 800, 380, 1010), fill=(28, 32, 30))
    for _ in range(12):
        a, b, c, d = 60 + rng.integers(0, 320), 60 + rng.integers(0, 320), 800 + rng.integers(0, 210), 800 + rng.integers(0, 210)
        draw.line([(int(a), 800), (int(b), 1010)], fill=(95, 95, 90), width=int(rng.integers(1, 4)))
        draw.line([(60, int(c)), (380, int(d))], fill=(80, 84, 80), width=int(rng.integers(1, 3)))
    draw.polygon([(215, 900), (225, 925), (205, 925)], fill=(240, 240, 240))
    for y, size, tone, text in ((860, 24, 235, "Drive to the harbour and find the car"), (895, 16, 170, "Mission 14  -  $ 12,450  -  22:47"),
                                (920, 12, 110, "small grey caption, distance 0.8 km")):
        draw.text((1300, y), text, font=ImageFont.load_default(size), fill=(tone,) * 3)
    return np.asarray(im).astype(float)


# ---- capture path ---------------------------------------------------------
def encode(img, quality):
    out = io.BytesIO()
    Image.fromarray(np.clip(np.floor(img + 0.5), 0, 255).astype(np.uint8)).save(out, "JPEG", quality=quality, subsampling=1)
    return out.getvalue()


def quality_for(img, size):
    low, high = 5, 97
    while low < high:
        middle = (low + high + 1) // 2
        low, high = (middle, high) if len(encode(img, middle)) <= size else (low, middle - 1)
    return low


def decode(data):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-f", "mjpeg", "-i", "-", "-f", "rawvideo", "-pix_fmt", "yuvj422p", "-"],
                         input=data, capture_output=True, check=True).stdout
    a = np.frombuffer(raw, np.uint8)
    u, v = a[W * H:W * H * 3 // 2].reshape(H, W // 2), a[W * H * 3 // 2:].reshape(H, W // 2)
    pair = lambda p: ((p[0::2].astype(int) + p[1::2] + 1) >> 1).astype(np.float32)
    return a[:W * H].reshape(H, W).astype(np.float32), np.stack([pair(u), pair(v)], -1)


def reference_luma(img):
    return (img @ np.array([0.299, 0.587, 0.114])).astype(np.float32)


def measure(o, ref, region):
    top, bottom, left, right = region
    cut = lambda a: a[top:bottom, left:right]
    fine = lambda a: a - gaussian_filter(a, 1.5)
    detail, kept = cut(fine(ref)), cut(fine(o))
    gain = float((detail * kept).sum() / (detail ** 2).sum())
    steps = abs(np.diff(o - ref, axis=1))[top:bottom, left:right - 1]
    x = np.arange(left, right - 1) % 8
    return (float(np.sqrt((cut(o - ref) ** 2).mean())), gain, float(np.sqrt(((kept - gain * detail) ** 2).mean())),
            float(steps[:, x == 7].mean() / steps[:, (x >= 1) & (x <= 5)].mean()))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--kb", type=int, nargs="+", default=[131, 160, 225])
    parser.add_argument("--grain", type=float, default=0.0, help="film grain of the source, sigma in code values")
    parser.add_argument("--strength", type=float, nargs="+", default=[0.7, 1.0])
    args = parser.parse_args()
    base = scene()
    ref = reference_luma(hud(base))
    if args.grain:
        noise = gaussian_filter(np.random.default_rng(1).standard_normal((H, W)), 0.6)
        base = base + (noise / noise.std() * args.grain)[..., None]
    img = hud(base)
    assert np.array_equal(clean_luma(ref, 0.0), np.clip(ref, 0, 255)), "strength 0 must not change the picture"
    worse = 0
    for kb in args.kb:
        quality = quality_for(img, kb * 1000)
        luma, _ = decode(encode(img, quality))
        print(f"{kb} kB per picture, JPEG quality {quality}, grain {args.grain}:  rms gain noise block")
        for name, region in REGIONS.items():
            before = measure(luma, ref, region)
            row = [("jpeg", before)] + [(f"s={s}", measure(clean_luma(luma, s), ref, region)) for s in args.strength]
            worse += sum(m[0] > before[0] * 1.005 for _, m in row[1:])
            print(f"  {name:11}" + "  |  ".join(f"{n} {m[0]:.2f} {m[1]:.2f} {m[2]:.2f} {m[3]:.2f}" for n, m in row))
    print(f"regions with a larger error than the JPEG itself: {worse}")


if __name__ == "__main__":
    main()

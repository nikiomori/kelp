"""The app icon's render (scripts/icon/render.swift, 1280 px) → everything drawn from it. Run by scripts/icon.sh.
python3 scripts/icon/build.py <render.raw> [AppIcon|AppIconDev|AppIconBraces]

Two kelp blades bent into { } around a lit text cursor: Kelp's own icon in black, smoked glass. For each icon: the Icon Composer document (.icon), in layers, so
macOS 26 draws it in every icon style, and the flat .icns that macOS 14 and 15 draw. From AppIcon also the README's logo
and the phone page's icons. Dev and Beta stand in blueprint blue, with a grid. The icons to choose from in Settings ›
Appearance are pictures in KelpKit: these two, one in the sea's colors, and the forest, Kelp's first icon, which isn't drawn here."""
import json, os, shutil, subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

RAW, ONLY = sys.argv[1], sys.argv[2:]
W = 1280
PLATE = 824 / 1024   # Apple's template: the plate is 824 of 1024
X, Y = np.meshgrid((np.arange(W) + .5) / W * 2 - 1, 1 - (np.arange(W) + .5) / W * 2)
frame = np.fromfile(RAW, np.float32).reshape(W, W, 4)
LIGHT, ALPHA = frame[..., :3].astype(float), np.clip(frame[..., 3:], 0, 1).astype(float)
CURSOR = (np.abs(X) < .12)[..., None]   # the cursor stands alone in the middle; everything outside is blade
rgb = lambda *c: np.array(c, float)
luma = lambda c: c.mean(-1, keepdims=True)

CHOICES = {"AppIcon": "black", "AppIconDev": "blueprint", "AppIconBraces": "braces"}   # AppIcon in KelpKit
LOOKS = {   # the water from floor to surface, the lamp's scatter in it, and the blades' tint (None: as rendered)
    "AppIconBraces": dict(water=[(.0007, .0124, .0238), (.0014, .0527, .0735), (.0105, .2232, .252)],
                    surface=(.035, .26, .252), lit=(.16, .50, .36), wide=(.16, .62, .42), tint=None, grid=0),
    "AppIconDev": dict(water=[(.002, .008, .045), (.006, .035, .16), (.03, .16, .56)],
                       surface=(.06, .20, .42), lit=(.14, .34, .62), wide=(.14, .36, .70), tint=(.62, .86, 1.25), grid=.16),
    "AppIcon": dict(water=[(.0012, .0012, .0014), (.0035, .0036, .004), (.016, .0165, .018)],
                         surface=(.022, .023, .025), lit=(.05, .05, .05), wide=(.075, .073, .068), tint="graphite", grid=0,
                         near=(1, .94, .82)),
}


def step(a, b, t):
    k = np.clip((t - a) / (b - a), 0, 1)
    return (k * k * (3 - 2 * k))[..., None]


def blur(mask, radius):
    image = Image.fromarray((np.clip(mask, 0, 1) * 255).astype("uint8")).filter(ImageFilter.GaussianBlur(radius * W / 1024))
    return np.asarray(image, float) / 255


def tone(v):
    v = v * .82
    v = np.clip(v * (2.51 * v + .03) / (v * (2.43 * v + .59) + .14), 0, 1)
    return np.where(v <= .0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - .055)


def picture(color, alpha=None):
    a = np.ones((W, W)) if alpha is None else alpha
    return Image.fromarray(np.dstack([(color * 255 + .5).astype("uint8"), (a * 255 + .5).astype("uint8")]), "RGBA")


DISTANCE = np.hypot(X, np.maximum(np.abs(Y) - .33, 0))   # from the cursor
NEAR, WIDE = np.exp(-(DISTANCE / .085) ** 1.15)[..., None], np.exp(-(DISTANCE / .36) ** 1.5)[..., None]


def glow(look, dark):
    return rgb(*look.get("near", (1, .90, .55))) * .62 * NEAR + rgb(*look["wide"]) * .42 * WIDE * (1 - dark * .35)


def water(look, dark):
    """The plate behind the blades, with the lamp's light and the blades' shadow in it, out to the canvas's edges."""
    t = np.clip(.5 + Y / 1.65, 0, 1)
    floor, middle, top = (rgb(*c) for c in look["water"])
    c = floor * (1 - step(0, .6, t)) + middle * step(0, .6, t)
    c = c * (1 - step(.45, 1.05, t)) + top * step(.45, 1.05, t)
    c = c + rgb(*look["surface"]) * .7 * np.exp(-((X + .25) ** 2 + (Y - .95) ** 2) * 1.3)[..., None]
    c = c + rgb(*look["lit"]) * np.exp(-(X ** 2 * 2.2 + np.maximum(np.abs(Y) - .25, 0) ** 2 * 3) * 5)[..., None] * .5
    if look["grid"]:
        cell = PLATE / 4
        line = (np.minimum(np.abs((X / cell + .5) % 1 - .5), np.abs((Y / cell + .5) % 1 - .5)) * cell < .0022)[..., None]
        c = c + rgb(.5, .75, 1) * look["grid"] * line
    c = c * (1 - dark) + c * rgb(.22, .22, .26) * dark
    shadow = np.roll(np.roll(blur(ALPHA[..., 0], 26), int(.03 * W), 0), int(.01 * W), 1)[..., None]
    return tone(c * (1 - .62 * shadow) + glow(look, dark))


def blades(look):
    """The blades and the cursor in one straight-alpha color, graded: more color, and amber on the side facing the lamp."""
    c = LIGHT / np.maximum(ALPHA, 1e-3)
    if look["tint"] == "graphite":   # smoked glass: only the light on it, brighter where it faces the lamp
        c = luma(c) ** 1.3 * (.55 + .75 * step(.60, .20, np.abs(X))) * rgb(1.03, 1, .95)
    elif look["tint"]:
        c = luma(c) * .55 * rgb(*look["tint"]) + c[..., [0, 1, 1]] * rgb(.25, .40, .75)
    else:
        c = np.clip(luma(c) + (c - luma(c)) * 1.28, 0, None)
        amber = step(.52, .20, np.abs(X))
        c = c * (1 - amber + amber * rgb(1.22, .98, .38))
    c = np.where(CURSOR, LIGHT / np.maximum(ALPHA, 1e-3), c + glow(look, 0) * .3)
    return tone(c)


def on_plate(image, size=1024):
    """The plate alone, filling the canvas: how Icon Composer takes a layer."""
    edge = W * (1 - PLATE) / 2
    return image.resize((size, size), Image.LANCZOS, box=(edge, edge, W - edge, W - edge))


def flat(back, front):
    """The whole icon as a picture on Apple's template: rounded plate, lit rim, soft shadow under it."""
    whole = Image.alpha_composite(back, front)
    big = Image.new("L", (W * 2, W * 2), 0)
    u = W * 2 / 1024
    ImageDraw.Draw(big).rounded_rectangle([100 * u, 100 * u, 924 * u, 924 * u], 185.4 * u, fill=255)
    mask = np.asarray(big.resize((W, W), Image.LANCZOS), float) / 255
    rim = np.clip(mask - np.roll(blur(mask, 2.2), int(W * .0022), 0), 0, 1)[..., None] * .55 * (Y[..., None] * .5 + .6)
    color = np.clip(np.asarray(whole, float)[..., :3] / 255 + rim, 0, 1)
    shadow = np.roll(blur(mask, 10), int(W * 10 / 1024), 0) * .30
    alpha = mask + shadow * (1 - mask)
    color = color * (mask / np.maximum(alpha, 1e-6))[..., None]
    return picture(color, alpha).resize((1024, 1024), Image.LANCZOS)


def document(look):
    srgb = lambda c: "srgb:%.5f,%.5f,%.5f,1.00000" % tuple(tone(rgb(*c)))
    shade = lambda c: tuple(np.array(c) * (.22, .22, .26))
    only = lambda *hidden: [{"value": "none" in hidden}] + [
        {"appearance": a, "value": a in hidden} for a in ("dark", "tinted")]
    layer = lambda name, *hidden: {"image-name": f"{name}.png", "name": name, "hidden-specializations": only(*hidden)}
    group = lambda name, *layers: {
        "name": name, "layers": list(layers), "shadow": {"kind": "none", "opacity": .5}, "specular": False,
        "translucency": {"enabled": False, "value": .5}, "lighting": "combined"}
    top, bottom = look["water"][2], look["water"][0]
    return {
        "fill-specializations": [
            {"value": {"linear-gradient": [srgb(top), srgb(bottom)]}},
            {"appearance": "dark", "value": {"linear-gradient": [srgb(shade(top)), srgb(shade(bottom))]}}],
        # Clear and Tinted ("tinted") hide the water, and draw the blades and the lamp's glow over the system's glass.
        "groups": [group("Cursor", layer("cursor")), group("Blades", layer("blades")),
                   group("Water", layer("glow", "none", "dark"), layer("water", "dark", "tinted"),
                         layer("water-dark", "none", "tinted"))],
        "supported-platforms": {"squares": ["macOS"]}}


def icns(image, path):
    with tempfile.TemporaryDirectory() as folder:
        icons = os.path.join(folder, "icon.iconset")
        os.mkdir(icons)
        for size in (16, 32, 128, 256, 512):
            image.resize((size, size), Image.LANCZOS).save(f"{icons}/icon_{size}x{size}.png")
            image.resize((size * 2, size * 2), Image.LANCZOS).save(f"{icons}/icon_{size}x{size}@2x.png")
        subprocess.run(["iconutil", "-c", "icns", icons, "-o", path], check=True)
    print("wrote", path)


for name, look in LOOKS.items():
    if ONLY and name not in ONLY:
        continue
    objects = blades(look)
    front = picture(objects, ALPHA[..., 0])
    back = picture(water(look, 0))
    icon = flat(back, front)
    icon.resize((512, 512), Image.LANCZOS).save(f"Sources/KelpKit/Resources/AppIcons/{CHOICES[name]}.png", optimize=True)
    if name == "AppIconBraces":
        continue   # only a choice in Settings, never the app's own icon
    layers = {"cursor": picture(objects, ALPHA[..., 0] * CURSOR[..., 0]),
              "blades": picture(objects, ALPHA[..., 0] * ~CURSOR[..., 0]),
              "glow": picture(np.ones((W, W, 3)), np.clip(NEAR * .55 + WIDE * .22, 0, 1)[..., 0]),
              "water": back.convert("RGB"), "water-dark": picture(water(look, 1)).convert("RGB")}
    folder = f"Resources/{name}.icon"
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(f"{folder}/Assets")
    for layer, image in layers.items():
        on_plate(image).save(f"{folder}/Assets/{layer}.png", optimize=True)
    with open(f"{folder}/icon.json", "w") as file:
        json.dump(document(look), file, indent=2)
        file.write("\n")
    print("wrote", folder)
    icns(icon, f"Resources/{name}.icns")
    if name == "AppIcon":
        icon.resize((240, 240), Image.LANCZOS).save("docs/kelp-logo.png", optimize=True)
        phone = "Sources/Daemon/Resources/phone/icons"
        for size in (192, 512):
            icon.resize((size, size), Image.LANCZOS).save(f"{phone}/{size}.png", optimize=True)
        # iOS and Android round these themselves; Android may cut to a circle, so there the plate has more water around.
        square = Image.alpha_composite(back, front).convert("RGB")
        on_plate(square, 180).save(f"{phone}/180.png", optimize=True)
        edge = W * .055
        square.resize((512, 512), Image.LANCZOS, box=(edge, edge, W - edge, W - edge)).save(f"{phone}/maskable.png", optimize=True)

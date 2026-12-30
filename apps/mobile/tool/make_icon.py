"""Launcher icon: a camera lens inside a speech bubble (you talk to the camera).
    python tool/make_icon.py
"""
from pathlib import Path
from PIL import Image, ImageDraw

RES = Path(__file__).resolve().parents[1] / "android/app/src/main/res"
BG, WHITE, DARK, BLUE = "#101620", "#f4f7fb", "#101620", "#38bdf8"


def art(scale: float) -> Image.Image:
    """Bubble centred on a transparent 1080 px square."""
    im = Image.new("RGBA", (1080, 1080))
    d = ImageDraw.Draw(im)
    c = lambda *v: [540 + x * scale for x in v]
    d.rounded_rectangle(c(-300, -270, 300, 210), 130 * scale, fill=WHITE)
    d.polygon([(540 + x * scale, 540 + y * scale) for x, y in [(-190, 180), (-20, 180), (-190, 330)]], fill=WHITE)
    for r, col in [(165, DARK), (105, BLUE), (52, DARK)]:
        d.ellipse(c(-r, -30 - r, r, -30 + r), fill=col)
    d.ellipse(c(45, -115, 85, -75), fill=WHITE)
    return im


for name, k in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
    out = RES / f"mipmap-{name}"
    art(.78).resize((int(108 * k),) * 2, Image.LANCZOS).save(out / "ic_launcher_foreground.png")
    full = Image.new("RGBA", (1080, 1080))
    ImageDraw.Draw(full).rounded_rectangle([40, 40, 1040, 1040], 230, fill=BG)
    full.alpha_composite(art(1.15))
    full.resize((int(48 * k),) * 2, Image.LANCZOS).save(out / "ic_launcher.png")
(RES / "mipmap-anydpi-v26").mkdir(exist_ok=True)
(RES / "mipmap-anydpi-v26/ic_launcher.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
""")
(RES / "values/ic_launcher_background.xml").write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">{BG}</color>
</resources>
""")
full.save(RES.parents[4] / "tool/icon-1080.png")

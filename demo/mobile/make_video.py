"""Demo video of the Android app: demo/out/cammind-app-demo.mp4 (1920x1080).

    python demo/mobile/make_video.py film     # the real app, drawn frame by frame on the PC (flutter test)
    python demo/mobile/make_video.py          # voice, captions, phone frame, music

Voice: edge-tts (only the narration text is sent). Music and helpers come from demo/scripts/make_demo.py.
"""
import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import imageio_ffmpeg
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "apps/mobile"
WORK = ROOT / "demo/out/mobile"
OUT = ROOT / "demo/out/cammind-app-demo.mp4"
FF = imageio_ffmpeg.get_ffmpeg_exe()
VOICE = "en-US-AndrewNeural"
W, H, FPS = 1920, 1080, 30
BG, INK, MUTED, BLUE = "#0a0c10", "#f1f4f8", "#9aa3b2", "#38bdf8"
PH, PW = 988, 468  # the phone's screen in the video
PX, PY = 1200, 46
LEAD, TAIL = .3, .55


def film() -> None:
    WORK.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "FILM": WORK.as_posix(), "FFMPEG": FF}

    def one(names: str) -> int:
        cmd = f'flutter test --no-pub test/film_test.dart --name "{names}"'  # cmd.exe needs the quotes
        return subprocess.run(cmd, cwd=APP, env=env, shell=True).returncode

    with ThreadPoolExecutor(2) as pool:
        if any(pool.map(one, ["door|gate", "network|refuse|count"])):
            sys.exit("filming failed")


# name, voice, big words, small words, (clip, from, to) or None. Marks are "name" or "name+seconds".
SHOTS = [
    ("01", "This is CamMind, now as an Android app. You tell your camera what to watch for, in plain English.",
     "CamMind\nfor Android", "Tell your camera what to watch for.", ("door", "0", "watch")),
    ("02", "It finds people and objects right on the phone. No internet and no cloud server are needed.",
     "Runs on\nthe phone", "No cloud. No server.\nChecked on the device.", ("door", "watch", "type")),
    ("03", "Type a rule the way you would say it to a guard.",
     "Say it in\nplain English", "No settings to learn.", ("door", "type", "understood")),
    ("04", "Before anything starts, CamMind shows exactly what it understood: who, where, and for how long.",
     "It shows what\nit understood", "You check it, then start.", ("door", "understood", "waiting")),
    ("05", "Now it watches the door. Someone walks in, and stays. After six seconds, one clear alert.",
     "One clear\nalert", "Not a ping for every movement.", ("door", "waiting+3.2", "proof")),
    ("06", "Every alert keeps its proof. The picture, the reason, and the rule behind it.",
     "Every alert\nhas proof", "Picture, reason and rule.", ("door", "proof", "end")),
    ("07", "It counts people too. Here, more than two on the shop floor sets it off.",
     "Counts\npeople", "\"Alert me if more than 2 people\nare on the shop floor\"", ("count", "watch", "end")),
    ("08", "And it knows when someone crosses a line, like a gate, and which way they went.",
     "Watches\na line", "\"Tell security if anyone enters\nthrough the gate\"", ("gate", "watch", "end")),
    ("08a", "Now it also works with real security cameras. Tap find cameras, and it scans your Wi-Fi for them.",
     "Finds your\nIP cameras", "ONVIF, RTSP and JPEG cameras\non the same Wi-Fi.\n(Simulated cameras shown here.)", ("network", "find", "connect")),
    ("08b", "Enter the camera's own login, and CamMind works out the stream address and shows the live picture.",
     "Connects and\nstreams", "It finds the stream address\nfor you.", ("network", "connect", "rule")),
    ("08c", "Then mark an area, add a rule, and an ordinary camera becomes one that tells you what matters.",
     "Same rules,\nany camera", "Mark an area. Write a rule.", ("network", "rule", "waiting")),
    ("08d", "The alert comes with its picture, ready to share.",
     "Alerts from\nany camera", "Share the picture and the reason.", ("network", "alert", "end")),
    ("09", "Some things it will not do. It does not recognise who a person is, so it says so, and suggests a rule that works.",
     "Honest about\nits limits", "No face recognition.", ("refuse", "type", "end")),
    ("10", "CamMind. Tell your cameras what to watch for.",
     "", "", None),
]  # fmt: skip


def run(args: list) -> None:
    r = subprocess.run([str(a) for a in args], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        sys.exit(f"{args[:5]}\n{r.stderr[-2500:]}")


def seconds(p: Path) -> float:
    t = subprocess.run([FF, "-i", str(p)], capture_output=True, text=True).stderr
    h, m, s = re.search(r"Duration: (\d+):(\d+):([\d.]+)", t).groups()
    return int(h) * 3600 + int(m) * 60 + float(s)


def font(weight: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(APP / f"fonts/Inter-{weight}.ttf"), size)


def still(name: str, big: str, small: str, phone: bool) -> Path:
    im = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(im)
    if phone:
        d.multiline_text((150, 340), big, font=font("Bold", 108), fill=INK, spacing=18)
        y = 340 + 134 * (big.count("\n") + 1) + 34
        d.multiline_text((154, y), small, font=font("Medium", 44), fill=MUTED, spacing=16)
        d.rounded_rectangle([PX - 14, PY - 14, PX + PW + 14, PY + PH + 14], 58, fill="#1b212c", outline="#39424f", width=2)
    else:
        icon = Image.open(APP / "tool/icon-1080.png").resize((250, 250), Image.LANCZOS)
        im.paste(icon, ((W - 250) // 2, 190), icon)
        d.text((W / 2, 540), "CamMind", font=font("Bold", 120), fill=INK, anchor="mm")
        d.text((W / 2, 660), "Tell your cameras what to watch for.", font=font("Medium", 50), fill=BLUE, anchor="mm")
        d.text((W / 2, 790), "Khurram Shahid  ·  Witnex Labs", font=font("Medium", 38), fill=INK, anchor="mm")
        d.text((W / 2, 985), "Real app screens, rendered on a PC with recorded clips and simulated network cameras. "
               "Sample videos: Intel IoT DevKit, CC BY 4.0.", font=font("Regular", 25), fill=MUTED, anchor="mm")
    p = WORK / f"{name}.png"
    im.save(p)
    return p


def shot(s) -> tuple[Path, float]:
    name, words, big, small, clip = s
    voice = WORK / f"{name}.mp3"
    stamp = voice.with_suffix(".txt")
    if not voice.exists() or not stamp.exists() or stamp.read_text() != words:
        run([sys.executable, "-m", "edge_tts", "--voice", VOICE, "--rate=-4%", "--text", words, "--write-media", voice])
        stamp.write_text(words)
    total = seconds(voice) + LEAD + TAIL
    base = still(name, big, small, clip is not None)
    args = [FF, "-y", "-loop", "1", "-r", FPS, "-i", base]
    if clip:
        marks = {"0": 0.0, **json.loads((WORK / f"{clip[0]}.json").read_text())}
        a, b = (marks[k] + float(plus or 0) for k, _, plus in (c.partition("+") for c in clip[1:]))
        speed = 1.0
        if b - a > total:  # a little faster is fine; more than that and the voice waits for the picture
            speed = min(1.25, (b - a) / total)
        total = max(total, (b - a) / speed)
        args += ["-ss", f"{a:.3f}", "-t", f"{b - a:.3f}", "-i", WORK / f"{clip[0]}.mp4", "-loop", "1", "-r", FPS, "-i", WORK / "mask.png"]
        graph = (f"[1:v]setpts=(PTS-STARTPTS)/{speed:.4f},fps={FPS},scale={PW}:{PH}:flags=lanczos,"
                 f"tpad=stop_mode=clone:stop_duration=30[c];[2:v]format=gray[m];[c][m]alphamerge[p];"
                 f"[0:v][p]overlay={PX}:{PY}:shortest=0,trim=duration={total:.3f},format=yuv420p[v];")
        n = 3
    else:
        total += 2.5
        graph = f"[0:v]trim=duration={total:.3f},fade=t=in:d=0.4,fade=t=out:st={total - .8:.3f}:d=0.8,format=yuv420p[v];"
        n = 1
    ms = int(LEAD * 1000)
    graph += f"[{n}:a]aresample=48000,aformat=channel_layouts=stereo,adelay={ms}|{ms},apad,atrim=0:{total:.3f}[a]"
    out = WORK / f"seg-{name}.mp4"
    run([*args, "-i", voice, "-filter_complex", graph, "-map", "[v]", "-map", "[a]", "-c:v", "libx264", "-preset", "medium",
         "-crf", "17", "-r", FPS, "-c:a", "aac", "-b:a", "192k", "-t", f"{total:.3f}", out])
    return out, total


def main() -> None:
    big = Image.new("L", (PW * 4, PH * 4))
    ImageDraw.Draw(big).rounded_rectangle([0, 0, PW * 4 - 1, PH * 4 - 1], 44 * 4, fill=255)
    big.resize((PW, PH), Image.LANCZOS).save(WORK / "mask.png")
    with ThreadPoolExecutor(3) as pool:
        parts = list(pool.map(shot, SHOTS))
    total = sum(t for _, t in parts)
    print([(s[0], round(t, 1)) for s, (_, t) in zip(SHOTS, parts)], round(total, 1))
    (WORK / "list.txt").write_text("".join(f"file '{p.as_posix()}'\n" for p, _ in parts))
    run([FF, "-y", "-f", "concat", "-safe", "0", "-i", WORK / "list.txt", "-c", "copy", WORK / "joined.mp4"])
    sys.path.insert(0, str(ROOT / "demo/scripts"))
    import make_demo  # only for its synthesized music

    make_demo.EDIT = WORK
    music = make_demo.make_music(total)
    run([FF, "-y", "-i", WORK / "joined.mp4", "-i", music, "-filter_complex",
         "[1:a]aresample=48000,volume=0.10[m];[0:a][m]amix=inputs=2:duration=first:normalize=0,loudnorm=I=-14:TP=-1.5:LRA=11,aresample=48000[a]",
         "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", OUT])
    print(OUT)


film() if sys.argv[1:2] == ["film"] else main()

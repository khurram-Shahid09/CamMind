"""Cut the sample clips into assets/clips/*.bin and precompute boxes for the tests and the demo video.

    uv run --no-project --with onnxruntime --with opencv-python-headless --with numpy python tool/pack_clips.py <clip>

A .bin is: uint32 count, count+1 uint32 offsets, then JPEG frames at 10 fps. The boxes in
test/boxes/*.json come from the same model and input size as the phone (test and video only).
Clips: Intel IoT DevKit sample videos, CC BY 4.0 (infra/test-streams/SOURCES.md).
"""
import json
import struct
import sys
from pathlib import Path

import cv2
import numpy as np
import onnxruntime as ort

APP = Path(__file__).resolve().parents[1]
CLIPS = APP.parents[1] / "infra" / "test-streams" / "clips"
CUTS = {"home_backdoor": (4, 24), "school_gate": (38, 53), "workshop_press": (34, 54), "office_reception": (9, 33)}
FPS = 10

options = ort.SessionOptions()
options.intra_op_num_threads = 5
session = ort.InferenceSession(str(APP / "assets/model/dfine-s.onnx"), options, providers=["CPUExecutionProvider"])

for name in sys.argv[1:]:
    start, end = CUTS[name]
    video = cv2.VideoCapture(str(CLIPS / f"{name}.mp4"))
    fps = video.get(cv2.CAP_PROP_FPS)
    frames, boxes, at = [], [], 0
    while video.grab():
        t = at / fps
        at += 1
        if t >= end or len(frames) >= (end - start) * FPS:
            break
        if t < start + len(frames) / FPS:
            continue
        image = video.retrieve()[1]
        image = cv2.resize(image, (640, round(image.shape[0] * 640 / image.shape[1])), interpolation=cv2.INTER_AREA)
        jpeg = cv2.imencode(".jpg", image, [cv2.IMWRITE_JPEG_QUALITY, 80])[1].tobytes()
        frames.append(jpeg)
        if len(frames) % 2:  # the phone sees at most every other frame too
            rgb = cv2.cvtColor(cv2.imdecode(np.frombuffer(jpeg, np.uint8), 1), cv2.COLOR_BGR2RGB)
            x = cv2.resize(rgb, (416, 416)).astype("f").transpose(2, 0, 1)[None] / 255
            logits, found = session.run(["logits", "pred_boxes"], {"pixel_values": x})
            p = 1 / (1 + np.exp(-logits[0]))
            row = []
            for q in np.where(p.max(1) >= 0.4)[0]:
                cx, cy, w, h = found[0][q]
                corners = np.clip([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], 0, 1)
                row.append([int(p[q].argmax()), round(float(p[q].max()), 3), *[round(float(v), 4) for v in corners]])
        boxes.append(row)
    offsets, total = [0], 0
    for f in frames:
        total += len(f)
        offsets.append(total)
    out = APP / "assets/clips" / f"{name}.bin"
    out.write_bytes(struct.pack(f"<I{len(offsets)}I", len(frames), *offsets) + b"".join(frames))
    (APP / "test/boxes").mkdir(exist_ok=True)
    (APP / "test/boxes" / f"{name}.json").write_text(json.dumps(boxes))
    print(name, len(frames), "frames", out.stat().st_size // 1024, "KB")

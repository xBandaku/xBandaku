"""Add visible growth to the SVGs produced by the pinned Platane/snk action."""

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


MAX_SEGMENTS = 12
SVG_NS = "{http://www.w3.org/2000/svg}"
GROWTH_MARKER = "/* Contribution snake growth */"


def add_growth(path):
    svg = path.read_text(encoding="utf-8")
    root = ET.fromstring(svg)
    style = root.findtext(f"{SVG_NS}style", "")
    if GROWTH_MARKER in style:
        return

    # The generator fades each eaten contribution square to the empty color.
    meals = sorted({
        float(time)
        for time in re.findall(
            r"(\d+(?:\.\d+)?)%,\s*100%\s*\{\s*fill:\s*var\(--ce\)",
            style,
        )
    })
    if not meals and re.search(r'@keyframes\s+c[0-9a-z]+\s*\{', style):
        raise ValueError("Unrecognized contribution square keyframes")

    body = [
        rect for rect in root.findall(f"{SVG_NS}rect")
        if re.fullmatch(r"s s\d+", rect.get("class", ""))
    ]
    if not body and not meals:
        return

    duration = re.search(r"\.s\s*\{[^}]*\banimation:[^}]*?(\d+)ms", style)
    head_motion = re.search(r"@keyframes\s+s0\s*\{(.*?)\}\s*\.s\.s0", style, re.S)
    if not duration or not head_motion or len(body) < 2:
        if not meals and len(body) == 1:
            return
        raise ValueError("Unrecognized snake movement keyframes")

    duration_ms = int(duration[1])
    # Platane keeps the final head position at the last frame before 100%.
    last_frame = max(map(float, re.findall(r"(\d+(?:\.\d+)?)%", head_motion[1])))
    step_ms = duration_ms * (100 - last_frame) / 100
    if step_ms <= 0:
        raise ValueError("Could not determine the snake's frame interval")

    rules = [GROWTH_MARKER]
    extra_rects = []
    last_native = len(body) - 1
    visible_count = min(MAX_SEGMENTS, len(meals) + 1)
    for index in range(1, max(len(body), visible_count)):
        selector = f".s.s{index}"
        if index >= visible_count:
            rules.append(f"{selector}{{visibility:hidden}}")
            continue

        movement = f"s{index}"
        delay = 0
        if index > last_native:
            movement = f"s{last_native}"
            delay = (index - last_native) * step_ms
            selector = f".s.{movement}.grow-{index}"
            tail = ET.Element("rect", body[-1].attrib)
            tail.set("class", f"s {movement} grow-{index}")
            extra_rects.append(ET.tostring(tail, encoding="unicode"))

        reveal = f"snake-grow-{index}"
        rules.append(
            f"@keyframes {reveal}{{0%{{visibility:hidden}}"
            f"{meals[index - 1]:g}%,100%{{visibility:visible}}}}"
        )
        rules.append(
            f"{selector}{{animation:{movement} {duration_ms}ms linear {delay:g}ms infinite,"
            f"{reveal} {duration_ms}ms step-end infinite}}"
        )

    svg = svg.replace("</style>", "\n".join(rules) + "</style>", 1)
    if extra_rects:
        svg, count = re.subn(r'<rect\b(?=[^>]*\bclass="s s0")', "".join(extra_rects) + "<rect", svg, count=1)
        if count != 1:
            raise ValueError("Could not locate the snake head")
    ET.fromstring(svg)
    path.write_text(svg, encoding="utf-8")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("Usage: grow-snake.py SVG [SVG ...]")
    for filename in sys.argv[1:]:
        add_growth(Path(filename))

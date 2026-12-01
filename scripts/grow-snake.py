"""Build a growing contribution snake that never revisits a grid cell."""

import re
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path


SVG_NS = "http://www.w3.org/2000/svg"
ROUTE_MARKER = "/* Non-crossing contribution snake */"
GRID_STEP = 16
DOT_OFFSET = 2
FRAME_MS = 100
MAX_SEGMENTS = 12
ET.register_namespace("", SVG_NS)


def update_snake(path):
    root = ET.parse(path).getroot()
    style = root.find(f"{{{SVG_NS}}}style")
    if style is None or not style.text:
        raise ValueError(f"{path}: missing SVG styles")
    if ROUTE_MARKER in style.text:
        return

    palette = re.search(r":root\s*\{[^}]*\}", style.text)
    cell_style = re.search(r"\.c\s*\{[^}]*\}", style.text)
    if not palette or not cell_style:
        raise ValueError(f"{path}: missing contribution grid styles")

    classes = dict(re.findall(
        r"\.c\.(c[0-9a-z]+)\s*\{\s*fill:\s*var\(--(c[1-4])\)", style.text,
    ))
    progress_colors = dict(re.findall(
        r"\.u\.(u\d+)\s*\{\s*fill:\s*var\(--(c[1-4])\)", style.text,
    ))
    grid = {}
    food = {}
    for rect in root.findall(f"{{{SVG_NS}}}rect"):
        names = rect.get("class", "").split()
        if names and names[0] == "c":
            position = (int(rect.get("x")) - DOT_OFFSET, int(rect.get("y")) - DOT_OFFSET)
            grid[position] = rect
            if len(names) > 1:
                food[position] = classes[names[1]]
        elif names and names[0] == "s":
            root.remove(rect)

    if not grid:
        raise ValueError(f"{path}: contribution grid is empty")
    min_x, max_x = min(x for x, _ in grid), max(x for x, _ in grid)
    min_y, max_y = min(y for _, y in grid), max(y for _, y in grid)
    columns = list(range(min_x, max_x + 1, GRID_STEP))

    # A continuous row-by-row sweep visits each cell once. Every tail segment
    # follows the same track one frame behind the segment in front of it.
    route = [(min_x, min_y - GRID_STEP)]
    for row, y in enumerate(range(min_y, max_y + 1, GRID_STEP)):
        route.extend((x, y) for x in (columns if row % 2 == 0 else reversed(columns)))
    if not grid.keys() <= set(route):
        raise ValueError(f"{path}: unexpected contribution grid spacing")

    duration = len(route) * FRAME_MS

    def percent(frame):
        return f"{frame * 100 / len(route):.8f}".rstrip("0").rstrip(".") + "%"

    def transform(point):
        x, y = point
        return f"transform:translate({x}px,{y}px)"

    moves = []
    for frame, point in enumerate(route):
        if 0 < frame < len(route) - 1:
            previous, following = route[frame - 1], route[frame + 1]
            if (previous[0] + following[0], previous[1] + following[1]) == (2 * point[0], 2 * point[1]):
                continue
        moves.append(f"{percent(frame)}{{{transform(point)}}}")
    moves.append(f"100%{{{transform(route[-1])}}}")

    rules = [
        ROUTE_MARKER,
        palette[0],
        re.sub(r"animation:[^;}]*(?:;|(?=\}))", "", cell_style[0]),
        f"@keyframes snake-track{{{''.join(moves)}}}",
        ".snake-segment{fill:var(--cs);shape-rendering:geometricPrecision}",
    ]
    meals = []
    meals_by_color = defaultdict(list)
    for frame, point in enumerate(route):
        if point not in food:
            continue
        color = food[point]
        name = f"meal-{frame}"
        rules.append(f"@keyframes {name}{{0%{{fill:var(--{color})}}"
                     f"{percent(frame)},100%{{fill:var(--ce)}}}}")
        grid[point].set("style", f"animation:{name} {duration}ms step-end infinite")
        grid[point].set("class", "c")
        meals.append(frame)
        meals_by_color[color].append(frame)

    for rect in root.findall(f"{{{SVG_NS}}}rect"):
        names = rect.get("class", "").split()
        if not names or names[0] != "u":
            continue
        color = progress_colors[names[1]]
        frames = meals_by_color[color]
        if not frames:
            root.remove(rect)
            continue
        keys = ["0%{transform:scaleX(0)}"]
        for count, frame in enumerate(frames, 1):
            keys.append(f"{percent(frame)}{{transform:scaleX({count / len(frames):.8f})}}")
        keys.append("100%{transform:scaleX(1)}")
        name = names[1]
        rules.append(f"@keyframes {name}{{{''.join(keys)}}}")
        rect.set("style", f"fill:var(--{color});transform-origin:{rect.get('x')}px 0;"
                          f"animation:{name} {duration}ms step-end infinite")

    for index in reversed(range(min(MAX_SEGMENTS, len(meals) + 1))):
        size = max(10, 14 - index)
        inset = (GRID_STEP - size) / 2
        movement = f"snake-track {duration}ms linear {index * FRAME_MS}ms infinite backwards"
        if index:
            reveal = f"snake-grow-{index}"
            rules.append(f"@keyframes {reveal}{{0%{{opacity:0}}"
                         f"{percent(meals[index - 1])},100%{{opacity:1}}}}")
            movement += f",{reveal} {duration}ms step-end infinite"
        ET.SubElement(root, f"{{{SVG_NS}}}rect", {
            "class": "snake-segment", "x": str(inset), "y": str(inset),
            "width": str(size), "height": str(size), "rx": "4",
            "style": f"animation:{movement}",
        })

    style.text = "\n" + "\n".join(rules) + "\n"
    path.write_text(ET.tostring(root, encoding="unicode") + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("Usage: grow-snake.py SVG [SVG ...]")
    for filename in sys.argv[1:]:
        update_snake(Path(filename))

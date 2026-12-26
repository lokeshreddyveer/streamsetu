#!/usr/bin/env python3
"""Writes the fixture playlist for the Mac UI tests: live channels in three groups and movies in two, all pointing at one short local video."""
import sys
out, media = sys.argv[1], sys.argv[2]
lines = ["#EXTM3U"]
for g, names in {"News": ["Alpha News", "Beta News"], "Sports": ["Gamma Sports", "Delta Sports"], "Kids": ["Epsilon Kids"]}.items():
    for i, n in enumerate(names):
        lines += [f'#EXTINF:-1 tvg-id="{n.replace(" ", "")}" tvg-name="{n}" group-title="{g}",{n}', f"{media}?live={n.replace(' ', '')}"]
for g, names in {"Action Movies": ["The Test Pattern (2019)", "Colour Bars (2021)", "Moving Bars (2020)"], "Drama Movies": ["Quiet Signal (2018)", "Long Take (2022)"]}.items():
    for n in names:
        n_id = sum(map(ord, n))
        lines += [f'#EXTINF:-1 tvg-name="{n}" group-title="{g}",{n}', media.rsplit("/", 1)[0] + f"/movie/test.mp4?id={n_id}"]
# Optional bulk for scroll measurements: STREAMSETU_FIXTURE_MOVIES=6000 adds that many movies in a handful of groups.
import os
bulk = int(os.environ.get("STREAMSETU_FIXTURE_MOVIES", "0"))
for i in range(int(os.environ.get("STREAMSETU_FIXTURE_CHANNELS", "0"))):
    n = f"Bulk Channel {i:05d}"
    lines += [f'#EXTINF:-1 tvg-id="bulk{i}" tvg-name="{n}" group-title="Bulk {i % 12}",{n}', f"{media}?live=bulk{i}"]
groups = ["Action", "Drama", "Comedy", "Thriller", "Family", "Documentary"]
for i in range(bulk):
    n = f"Bulk Movie {i:05d} ({1980 + i % 45})"
    lines += [f'#EXTINF:-1 tvg-name="{n}" group-title="{groups[i % len(groups)]} Movies",{n}', media.rsplit("/", 1)[0] + f"/movie/test.mp4?id={100000 + i}"]
open(out, "w").write("\n".join(lines) + "\n")

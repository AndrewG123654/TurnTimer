"""Plays the GPS for the robot tester: follows the route the app picked, makes the first turn, then misses the second on purpose.
Usage: drive.py <simulator id>"""
import json, math, os, subprocess, sys, time
F = "/tmp/turntimer-route.json"
while not os.path.exists(F): time.sleep(0.5)
time.sleep(0.5)
r = json.load(open(F)); line, ends = [tuple(p) for p in r["line"]], r["ends"]
def gap(a, b): return math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * 111320 * math.cos(math.radians(a[0])))
turn = next((e for e in ends[1:-1] if e > 1200), ends[-2])   # miss this one
along, way = 0.0, [line[0]]
for a, b in zip(line, line[1:]):
    along += gap(a, b); way.append(b)
    if along >= turn - 5: break
a, b = next(((way[-i], way[-1]) for i in range(2, len(way)) if gap(way[-i], way[-1]) > 30), (way[-2], way[-1]))
k = 900 / gap(a, b); way.append((b[0] + (b[0] - a[0]) * k, b[1] + (b[1] - a[1]) * k))
speed = max(12, min(28, (along + 500) / 110))
print(f"first turn at {ends[0]:.0f} m, missed turn at {turn:.0f} m, {speed:.0f} m/s", flush=True)
subprocess.run(["xcrun", "simctl", "location", sys.argv[1], "start", f"--speed={speed}", "--interval=1", "-"], input="\n".join(f"{p[0]:.6f},{p[1]:.6f}" for p in way), text=True, check=True)

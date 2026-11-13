#!/usr/bin/env python3
"""Walks the Agent Connector through what an agent does with a plan sheet, on the sample plan from
make-sample-plan.swift: place the sheet by its control points, add the spot elevations, read the contours
(labelled ones from their labels, the rest by a cut across them), build the ground surface, build the storm
network from the structure and pipe tables, and check the result against the sheet.

Civil Studio Desktop must be running with a drawing open and the Agent Connector on (Civil > Agent Connector).

    swift docs/scripts/make-sample-plan.swift /tmp/plan.pdf
    python3 docs/scripts/agent-connector-demo.py /tmp/plan.pdf [--picture plan.png]

An agent does the same through the same tools, deciding each step itself; this script is the fixed version,
for trying the connector and for checking it still works. Only the standard library is used.
"""
import base64, json, os, re, sys, urllib.request

info_path = os.environ.get("CIVILSTUDIO_AGENT_INFO") or os.path.expanduser("~/Library/Application Support/Civil Studio Desktop/agent-connector.json")
info = json.load(open(info_path))
if not info.get("port"):
    sys.exit("The Agent Connector is off: turn it on in Civil Studio Desktop (Civil > Agent Connector).")


def call(tool, **arguments):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}}).encode()
    request = urllib.request.Request("http://127.0.0.1:%d/mcp" % info["port"], data=body,
                                     headers={"Content-Type": "application/json", "Accept": "application/json, text/event-stream", "Authorization": "Bearer " + info["token"]})
    reply = json.loads(urllib.request.urlopen(request, timeout=300).read())
    if "error" in reply:
        sys.exit("%s: %s" % (tool, reply["error"]["message"]))
    result = reply["result"]
    text = next(c["text"] for c in result["content"] if c["type"] == "text")
    if result.get("isError"):
        sys.exit("%s: %s" % (tool, text))
    images = [base64.b64decode(c["data"]) for c in result["content"] if c["type"] == "image"]
    try:
        return json.loads(text), images
    except ValueError:
        return text, images


def say(step, what):
    print("%-22s %s" % (step, what))


pdf = os.path.abspath(sys.argv[1])
picture = sys.argv[sys.argv.index("--picture") + 1] if "--picture" in sys.argv else None

# 1. The drawing and the sheet.
drawing, _ = call("get_drawing")
say("get_drawing", "%s, in %s" % (drawing["name"], drawing["unit"]))
say("set_unit", call("set_unit", unit="feet")[0])
pages, _ = call("pdf_info", path=pdf)
say("pdf_info", "%d page(s), page 1 is %s in" % (pages["page_count"], pages["pages"][0]["inches"]))

# 2. Control points: each label sits beside its symbol, with its northing and easting written under it.
texts, _ = call("pdf_text", path=pdf, marks=True, coordinates="page")
rows = texts["text"]
control = []
for label in [r for r in rows if r[0].startswith("CP-") and r[5]]:
    def nearest(prefix):
        found = [r for r in rows if r[0].startswith(prefix) and abs(r[1] - label[1]) < 40 and abs(r[2] - label[2]) < 40]
        return float(min(found, key=lambda r: abs(r[2] - label[2]))[0].split()[1])
    control.append((label[5], [nearest("E "), nearest("N ")]))
control.sort(key=lambda c: c[1])
say("place_pdf", call("place_pdf", path=pdf, page_points=[control[0][0], control[-1][0]], drawing_points=[control[0][1], control[-1][1]])[0])

# 3. Spot elevations: a number with decimals beside a cross; the point is at the cross.
placed, _ = call("pdf_text", path=pdf, marks=True, numbers_only=True)
spots = [[r[5][0], r[5][1], float(r[0]), "SPOT"] for r in placed["text"] if r[5] and "." in r[0] and abs(r[4]) < 1 and 1000 < float(r[0]) < 1100]
say("add_points", call("add_points", points=spots, group="Spot Elevations")[0])

# 4. Contours. Which lines are they? The kind whose lines carry whole-number labels.
size = pages["pages"][0]
corner_a, corner_b = control[0][0], control[-1][0]
kinds, _ = call("pdf_linework", path=pdf)
contour_stroke = None
for stroke in sorted({k["stroke"] for k in kinds["kinds_of_line"] if "stroke" in k}):
    cut, _ = call("pdf_crossings", path=pdf, stroke=stroke, **{"from": corner_a, "to": corner_b})
    if any("label" in c for c in cut["crossed"]):
        contour_stroke, crossed = stroke, cut["crossed"]
say("pdf_linework", "contours are the %s lines" % contour_stroke)
interval = float(re.search(r"CONTOUR INTERVAL (\d+(?:\.\d+)?)", " ".join(r[0] for r in rows)).group(1))
# Along the cut the ground rises from one labelled contour to the next: the ones between step by the interval.
known = [i for i, c in enumerate(crossed) if "label" in c]
rising = crossed[known[-1]]["label"] > crossed[known[0]]["label"] if len(known) > 1 else True
elevations = {}
for i, c in enumerate(crossed):
    anchor = min(known, key=lambda k: abs(k - i))
    elevations[str(c["id"])] = crossed[anchor]["label"] + (i - anchor) * interval * (1 if rising else -1)
say("pdf_crossings", "%d contours on the cut, %d labelled; the rest counted from them at %g ft" % (len(crossed), len(known), interval))
imported, _ = call("import_pdf_linework", path=pdf, stroke=contour_stroke, layer="EG Contours", color=32, elevations="labels", more_elevations=elevations)
say("import_pdf_linework", "%d lines, %s" % (imported["drawn"], ", ".join("%g" % e for e, _ in imported["lines_at_each_elevation"])))
if imported.get("left_out_no_elevation"):
    sys.exit("contours left without an elevation: %s" % imported["left_out_no_elevation"])

# 5. The ground.
surface, _ = call("create_surface", name="EG", contour_layers=["EG Contours"], point_groups=["Spot Elevations"])
say("create_surface", "EG: %d points, %d triangles, %.2f to %.2f" % (surface["points"], surface["triangles"], surface["lowest"], surface["highest"]))

# 6. The tables, under the plan: cells on one line, left to right. The two tables sit side by side, so a
# structure's row is its name and the four cells after it, a pipe's row its name and the seven after it.
lines = {}
for r in rows:
    if abs(r[4]) < 1 and r[2] < corner_a[1]:
        lines.setdefault(round(r[2]), []).append(r)
structures, pipes = [], []
for _, line in sorted(lines.items(), reverse=True):
    cells = [c[0] for c in sorted(line, key=lambda c: c[1])]
    for i, cell in enumerate(cells):
        if re.match(r"^(CB|MH|HW)-\d+$", cell) and i + 4 < len(cells) and re.search(r"BASIN|MANHOLE|HEADWALL|INLET", cells[i + 1]):
            structures.append(cells[i:i + 5])
        if re.match(r"^P-\d+$", cell) and i + 7 < len(cells):
            pipes.append(cells[i:i + 8])
kind = lambda words: "manhole" if "MANHOLE" in words else ("headwall" if "HEADWALL" in words else "catch basin")
say("create_pipe_network", call("create_pipe_network", name="Storm", surface="EG")[0])
say("add_structures", call("add_structures", structures=[{"name": s[0], "type": kind(s[1]), "y": float(s[2]), "x": float(s[3]), "rim": float(s[4])} for s in structures])[0])
say("add_pipes", call("add_pipes", pipes=[{"name": p[0], "from": p[1], "to": p[2], "type": p[3], "invert_start": float(p[6]), "invert_end": float(p[7])} for p in pipes])[0])

# 7. Checks: the ground at each structure against the rim the table gives, and the network's own report.
ground, _ = call("sample_surface", surface="EG", points=[[float(s[3]), float(s[2])] for s in structures])
worst = max(abs(z - float(s[4])) for z, s in zip(ground["elevations"], structures))
say("sample_surface", "ground at the structures is within %.2f ft of the table's rims" % worst)
network, _ = call("get_pipe_network", network="Storm")
for p, row in zip(network["pipes"], pipes):
    say("  " + p["name"], "%s, %.2f ft at %.2f%% (the table: %s ft at %s), least cover %.2f" % (p["type"], p["length"], p["slope_percent"], row[4], row[5], p.get("least_cover", float("nan"))))
say("get_pipe_network", "problems: %s" % (network["problems"] or "none"))
if picture:
    _, images = call("render_plan")
    open(picture, "wb").write(images[0])
    say("render_plan", "saved %s" % picture)
if worst > 0.1 or network["problems"]:
    sys.exit(1)

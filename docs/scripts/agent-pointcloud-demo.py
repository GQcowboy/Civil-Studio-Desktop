#!/usr/bin/env python3
"""Walks the Agent Connector through what an agent does with a point cloud: describe it, classify it, look at
it from above, cut a section, drape a traced line onto it by two rules, follow an edge from one place on it,
crop it, and undo a step. The places are given on the command line, since they depend on the scan.

Civil Studio Desktop must be running with a drawing open that has a point cloud attached, and the Agent
Connector on (Civil > Agent Connector).

    python3 docs/scripts/agent-pointcloud-demo.py --line 60,69 240,69 --edge 134,62.2 [--pictures folder]

--line is a line to drape, as x,y vertices; --edge a place on a sharp edge to follow (a curb, the foot of a
wall, a roof ridge). An agent does the same through the same tools, choosing the places from the pictures;
this script is the fixed version, for trying the tools and for checking they still work. Only the standard
library is used. It changes the drawing (every change is one step in Edit > Undo).
"""
import base64, json, os, sys, time, urllib.request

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
    print("%-28s %s" % (step, what))


def points(flag):
    if flag not in sys.argv:
        return []
    out = []
    for word in sys.argv[sys.argv.index(flag) + 1:]:
        if word.startswith("--"):
            break
        out.append([float(v) for v in word.split(",")])
    return out


line, edges = points("--line"), points("--edge")
folder = sys.argv[sys.argv.index("--pictures") + 1] if "--pictures" in sys.argv else None


def keep(name, images):
    if folder and images:
        os.makedirs(folder, exist_ok=True)
        open(os.path.join(folder, name), "wb").write(images[0])

# 1. What the cloud is.
cloud, _ = call("get_point_cloud")
say("get_point_cloud", "%s: %d points, x %.1f to %.1f, y %.1f to %.1f, about %.3f apart, classes %s" % (
    cloud["name"], cloud["points"], cloud["extents"][0], cloud["extents"][2], cloud["extents"][1], cloud["extents"][3], cloud["point_spacing"],
    ", ".join("%s %s" % (c["name"], c["share"]) for c in cloud["classes"])))

# 2. Classes, if it has none. Long work answers "still working" and finishes by itself: get_drawing says when.
if all(c["class"] < 2 for c in cloud["classes"]):
    result, _ = call("auto_classify_point_cloud")
    while isinstance(result, str):
        time.sleep(3)
        drawing, _ = call("get_drawing")
        if "working" in drawing:
            say("  still working", drawing["working"][0]["done"])
            continue
        result = json.loads(drawing["finished_in_background"][-1]["result"])
    say("auto_classify_point_cloud", ", ".join("%s %s" % (c["name"], c["share"]) for c in result["classes"]) + "; ground under " + result["ground_found_under"])

# 3. Look at it: the whole scan, then by class.
text, images = call("render_point_cloud", color_by="elevation", width=1000)
keep("whole.png", images)
say("render_point_cloud", text.split(". ")[0])
text, images = call("render_point_cloud", color_by="class", width=1000)
keep("classes.png", images)

if len(line) >= 2:
    # 4. A section along the line's first stretch, then the line draped by two rules.
    section, images = call("point_cloud_section", **{"from": line[0], "to": line[1]})
    keep("section.png", images)
    say("point_cloud_section", "%d points along %.1f; lowest at the start %s, at the end %s" % (section["points"], section["length"], section["stations"][0][2], section["stations"][-1][2]))
    for rule, name in (("ground", "Ground line"), ("highest", "Top line")):
        draped, _ = call("drape_to_point_cloud", lines=[{"name": name, "vertices": line}], rule=rule)
        for b in draped["breaklines"]:
            gaps = ", %d with no points near (longest stretch %.1f)" % (b["vertices_with_no_points_near"], b["longest_stretch_without_points"]) if "vertices_with_no_points_near" in b else ""
            say("drape_to_point_cloud", "%s by %s: %d vertices, elevations %.2f to %.2f%s" % (b["name"], rule, b["vertices"], b["elevations"][0], b["elevations"][1], gaps))
        for name in draped.get("not_draped", []):
            say("drape_to_point_cloud", "%s: no points near it" % name)

for place in edges:
    # 5. An edge followed from one place on it.
    found, _ = call("extract_point_cloud_feature", kind="edge", at=[place], follow=True)
    r = found["results"][0]
    say("extract_point_cloud_feature", "edge of %d vertices, %.1f long, from %s to %s" % (r["vertices"], r["length"], r["start"], r["end"]) if r["found"] else r["why"])

# 6. The linework over the scan, then crop to the middle half, look, and take the crop off again with undo.
text, images = call("render_point_cloud", color_by="class", width=1100)
keep("linework.png", images)
x0, y0, x1, y1 = cloud["extents"]
say("crop_point_cloud", call("crop_point_cloud", around=[x0 + (x1 - x0) / 4, y0 + (y1 - y0) / 4, x1 - (x1 - x0) / 4, y1 - (y1 - y0) / 4])[0].split(". ")[0])
text, images = call("render_point_cloud", color_by="elevation", width=900)
keep("cropped.png", images)
say("undo", call("undo")[0])
drawing, _ = call("get_drawing")
say("get_drawing", "breaklines: " + ", ".join(b["name"] for b in drawing["breaklines"]))

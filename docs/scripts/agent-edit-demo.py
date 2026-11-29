#!/usr/bin/env python3
"""Walks the Agent Connector through changing what is already in a drawing: a pad's breaklines are made and a
hardscape built on them, then the edge is read vertex by vertex (get_breakline), its elevations and a grade
are changed and a vertex is added at a station (edit_breakline), and the hardscape's slope is read again; the
pad is moved in plan and in height (move_objects); a breakline is hidden and shown (set_visibility); if the
drawing has a point cloud, a crop box is made, switched off, resized and removed (crop_point_cloud,
set_point_cloud_crop); and the model is drawn as an orthographic view (render_3d).

Civil Studio Desktop must be running with a drawing open and the Agent Connector on (Civil > Agent Connector).

    python3 docs/scripts/agent-edit-demo.py [--at x,y] [--z elevation] [--pictures folder]

--at is the south-west corner of the 40 by 20 pad it draws (default 0,0) and --z its elevation there (default
100; give one above the ground, or the pad is under it in the pictures). An agent does the
same through the same tools; this script is the fixed version, for trying the tools and for checking they
still work. Only the standard library is used. It changes the drawing (every change is one step in Edit >
Undo).
"""
import base64, json, os, sys, urllib.request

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


x0, y0 = 0.0, 0.0
if "--at" in sys.argv:
    x0, y0 = [float(v) for v in sys.argv[sys.argv.index("--at") + 1].split(",")]
z0 = float(sys.argv[sys.argv.index("--z") + 1]) if "--z" in sys.argv else 100.0
folder = sys.argv[sys.argv.index("--pictures") + 1] if "--pictures" in sys.argv else None

drawing, _ = call("get_drawing")
say("get_drawing", "%s, in %s" % (drawing["name"], drawing["unit"]))

# A 40 by 20 pad rising 1 to the east, with a ridge up the middle.
edge = [[x0, y0, z0], [x0 + 40, y0, z0 + 1], [x0 + 40, y0 + 20, z0 + 1], [x0, y0 + 20, z0]]
made, _ = call("add_breaklines", lines=[{"name": "Demo Edge", "vertices": edge, "closed": True},
                                        {"name": "Demo Ridge", "vertices": [[x0 + 20, y0, z0 + 0.5], [x0 + 20, y0 + 20, z0 + 0.5]]}])
say("add_breaklines", made)
built, _ = call("create_hardscape", name="Demo Pad", perimeter="Demo Edge", grade_breaks=["Demo Ridge"], material="concrete", thickness=4)
say("create_hardscape", built if isinstance(built, str) else json.dumps(built)[:110])


def slope():
    found, _ = call("get_hardscape", hardscape="Demo Pad")
    return found.get("slope_percent", "?")


say("get_hardscape", "slope %s" % slope())

line, _ = call("get_breakline", name="Demo Edge", at=[x0 + 10, y0 + 1])
say("get_breakline", "%d vertices, stations %s; at station %.2f the line is at %.3f, grade %.2f%%" % (
    len(line["vertices"]), [v["station"] for v in line["vertices"]], line["at"]["station"], line["at"]["elevation"], line["at"]["grade_percent"]))

edited, _ = call("edit_breakline", name="Demo Edge", elevations=[{"vertex": 1, "elevation": z0 + 0.4}], grades=[{"vertex": 2, "percent": 1}],
                 insert=[{"station": 10, "elevation": z0 + 0.9}])
say("edit_breakline", "%s: elevations now %s" % (edited["changed"], [v["elevation"] for v in edited["vertices"]]))
say("get_hardscape", "slope %s" % slope())

moved, _ = call("move_objects", hardscapes=["Demo Pad"], **{"from": [x0, y0, z0 + 0.4], "to": [x0 + 5, y0 + 5, z0 + 1.4]})
say("move_objects", moved)
line, _ = call("get_breakline", name="Demo Edge")
say("get_breakline", "first vertex now %s, %s at %s" % (line["vertices"][0]["x"], line["vertices"][0]["y"], line["vertices"][0]["elevation"]))

hidden, _ = call("set_visibility", hide=["Demo Ridge"])
say("set_visibility", "hidden now: %s" % [h["name"] for h in hidden["hidden_now"]])
shown, _ = call("set_visibility", show=["Demo Ridge"])
say("set_visibility", "hidden now: %s" % [h["name"] for h in shown["hidden_now"]])

clouds = drawing.get("point_clouds") or []
if clouds:
    e = clouds[0]["extents"]
    mid = [(e[0] + e[2]) / 2, (e[1] + e[3]) / 2]
    cropped, _ = call("crop_point_cloud", cloud=clouds[0]["name"], box={"center": mid, "length": (e[2] - e[0]) / 2, "width": (e[3] - e[1]) / 2}, keep_existing=True)
    say("crop_point_cloud", cropped)
    name = call("get_drawing")[0]["point_cloud_crops"][-1]["name"]
    off, _ = call("set_point_cloud_crop", name=name, on=False)
    say("set_point_cloud_crop", "%s switched off: %s" % (name, [(c["name"], c["on"]) for c in off["crops"]]))
    sized, _ = call("set_point_cloud_crop", name=name, on=True, length=(e[2] - e[0]) / 4, rotation=30)
    say("set_point_cloud_crop", "resized: %s" % [c["box"] for c in sized["crops"] if c["name"] == name])
    gone, _ = call("set_point_cloud_crop", name=name, remove=True)
    say("set_point_cloud_crop", "removed; %d crop(s) left" % len(gone["crops"]))
else:
    say("crops", "no point cloud in the drawing: skipped")

for projection in ("perspective", "orthographic"):
    text, pictures = call("render_3d", extents=[x0 - 5, y0 - 5, x0 + 55, y0 + 35], elevations=[z0 - 1, z0 + 3], projection=projection, **{"from": 135}, tilt=35, width=900)
    say("render_3d", "%s (%d bytes)" % (text, len(pictures[0]) if pictures else 0))
    if folder and pictures:
        os.makedirs(folder, exist_ok=True)
        open(os.path.join(folder, "agent-edit-%s.png" % projection), "wb").write(pictures[0])

undone, _ = call("undo")
say("undo", undone)

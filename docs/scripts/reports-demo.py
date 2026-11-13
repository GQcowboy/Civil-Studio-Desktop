# reports-demo.py <civilstudio CLI> <folder>: builds a small job in <folder>/job.civil through the agent tools
# (two surfaces and a storm network), then makes the volumes, takeoff and trench reports as text, PDF and CSV,
# changes the drawing's volume unit and back, and renders each PDF's first page to a PNG beside it.
# The folder must not already hold job.civil.
import base64, json, subprocess, sys
cli, folder = sys.argv[1], sys.argv[2]
proc = subprocess.Popen([cli, "mcp", "--file", folder + "/job.civil"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
n = 0
def call(tool, **a):
    global n; n += 1
    proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": n, "method": "tools/call", "params": {"name": tool, "arguments": a}}) + "\n"); proc.stdin.flush()
    r = json.loads(proc.stdout.readline())["result"]
    text = r["content"][0]["text"]
    for c in r["content"]:
        if c["type"] == "image": open(a.get("_out", folder + "/out.png"), "wb").write(base64.b64decode(c["data"]))
    return ("ERROR: " if r["isError"] else "") + text
print(call("set_unit", unit="feet"))
import math
eg = [[x, y, 100 + 0.02 * x + 0.01 * y, "EG"] for x in range(0, 301, 50) for y in range(0, 201, 50)]
fg = [[x, y, 101.5 + 0.005 * x + 2 * math.sin(x / 60.0), "FG"] for x in range(0, 301, 50) for y in range(0, 201, 50)]
print(call("add_points", points=eg, group="EG")); print(call("add_points", points=fg, group="FG"))
print(call("create_surface", name="EG", point_groups=["EG"])[:80]); print(call("create_surface", name="FG", point_groups=["FG"])[:80])
print(call("create_pipe_network", name="Storm", surface="EG"))
print(call("add_structures", structures=[{"name": "CB-%d" % i, "type": "catch basin", "x": 20 + 45 * i, "y": 40 + 10 * (i % 3)} for i in range(6)] + [{"name": "MH-1", "type": "manhole", "x": 290, "y": 100}]))
print(call("add_pipes", pipes=[{"type": ["12 RCP", "15 RCP", "18 RCP"][i % 3], "from": "CB-%d" % i, "to": "CB-%d" % (i + 1), "invert_start": 95 - 0.3 * i, "invert_end": 94.7 - 0.3 * i} for i in range(5)] + [{"type": "24 RCP", "from": "CB-5", "to": "MH-1", "invert_start": 93.4, "invert_end": 93.0}])[:90])
print("---"); print(call("create_report", report="volumes", base="EG", comparison="FG", pdf=folder + "/volumes.pdf", csv="auto"))
print("---"); print(call("set_unit", volume_unit="cubic feet")); print(call("create_report", report="volumes", base="EG", comparison="FG")[:230])
print(call("set_unit", volume_unit="cubic yards")); print(call("get_drawing")[-260:])
print("---"); print(call("create_report", report="takeoff", pdf=folder + "/takeoff.pdf")[-420:])
print("---"); print(call("create_report", report="trench", pdf=folder + "/trench.pdf")[-700:])
for name in ("volumes", "takeoff", "trench"):
    print(call("pdf_render", path=folder + "/%s.pdf" % name, width=1300, _out=folder + "/%s.png" % name))
print(call("pdf_info", path=folder + "/trench.pdf"))

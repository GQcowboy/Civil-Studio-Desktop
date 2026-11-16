#!/usr/bin/env python3
"""Builds the parts library sources (Catalogs/source/*.json) from the dimension tables in Catalogs/data.

    python3 Catalogs/build_sources.py
    civilstudio build-catalog Catalogs/source/*.json -o App/CivilStudioDesktop/Resources/Catalogs

The data files are tables of published dimensions with the page each row came from; this script turns them
into pipe sizes and parts with shapes. Where a table gives no dimension for a part of a shape (a valve's
bonnet, a hydrant's nozzle cap), the shape is drawn in proportion and the part's description says so.
"""
import json, math, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from catalog_geometry import *

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
OUT = os.path.join(HERE, "source")
COLORS = {"Water": 5, "Fire": 1, "Gas": 2, "Electrical": 10, "Telecom": 30, "Sanitary": 3, "Storm": 4, "Irrigation": 94}


def load(name):
    path = os.path.join(DATA, name)
    return json.load(open(path)) if os.path.exists(path) else {}


def size(n):
    """6 -> 6", 1.25 -> 1-1/4"."""
    n = float(n)
    whole, frac = int(n), n - int(n)
    fr = {0.0: "", 0.125: "1/8", 0.25: "1/4", 0.375: "3/8", 0.5: "1/2", 0.625: "5/8", 0.75: "3/4", 0.875: "7/8"}.get(round(frac, 3))
    if fr is None: return ("%g" % n) + '"'
    if not fr: return '%d"' % whole
    return (("%d-%s" % (whole, fr)) if whole else fr) + '"'


def write(name, lib):
    lib["pipes"] = lib.get("pipes", [])
    lib["parts"] = lib.get("parts", [])
    with open(os.path.join(OUT, name + ".json"), "w") as f:
        json.dump(lib, f, indent=1)
        f.write("\n")
    print("%-28s %3d pipe sizes, %3d parts" % (name, len(lib["pipes"]), len(lib["parts"])))


def pipe_rows(rows, family, schedule=None, system=None):
    """One row per size of a family, smallest first; a table repeated for another service counts once."""
    seen, out = set(), []
    for r in rows:
        if r.get("family") != family: continue
        if schedule and schedule not in str(r.get("dr_or_schedule")): continue
        if system and r.get("size_system") != system: continue
        key = (float(r["nominal_in"]), r.get("size_system"))
        if key in seen or not r.get("od_in") or not r.get("min_wall_in"): continue
        seen.add(key)
        out.append(r)
    return sorted(out, key=lambda r: float(r["nominal_in"]))


def pipe(r, label, service, material, n=0.009, note=""):
    od, wall = float(r["od_in"]), float(r["min_wall_in"])
    notes = [r.get("standard", ""), "OD %.3f in" % od, "min wall %.3f in" % wall]
    psi = r.get("pressure_class_psi") or r.get("pressure_rating_psi")
    if psi: notes.append("%g psi" % psi)
    if note: notes.append(note)
    if r.get("verified") is False: notes.append("table not checked against a source")
    return {"name": '%s %s' % (size(r["nominal_in"]), label), "service": service, "material": material, "nominal": size(r["nominal_in"]),
            "id": round(od - 2 * wall, 4), "wall": wall, "n": n, "color": COLORS.get(service, 7), "notes": ", ".join(x for x in notes if x)}


PRESSURE = load("pipes-pressure.json").get("pipes", [])
CONDUIT = load("pipes-gas-conduit.json").get("pipes", [])
OD = {}   # outside diameters by (family, nominal), for the fittings that go on them


def family_pipes(rows, family, label, service, material, schedule=None, system=None, n=0.009, note="", key=None):
    out = []
    for r in pipe_rows(rows, family, schedule, system):
        out.append(pipe(r, label, service, material, n, note))
        OD[(key or label, float(r["nominal_in"]))] = (float(r["od_in"]), float(r["min_wall_in"]))
    return out


# --- Precast drainage and wastewater structures (from the precast catalog sheets in Catalogs/data) -----------

def inches(text, default=None):
    """The inches in a note such as 1'-5 1/2" (17.5 in)."""
    m = re.search(r"\(([\d.]+) in\)", str(text)) or re.search(r"^([\d.]+) in", str(text))
    return float(m.group(1)) if m else default


def unique(parts):
    seen = {}
    for p in parts:
        n = p["name"]
        seen[n] = seen.get(n, 0) + 1
        if seen[n] > 1: p["name"] = "%s (%d)" % (n, seen[n])
    return parts


def drainage_structures():
    d = load("structures-drainage-sanitary.json")
    maker = (d.get("source") or {}).get("agency") or "the precast catalog"
    parts, done = [], set()
    for s in d.get("structures", []):
        w = s.get("wall_thickness_in") or 6
        base = s.get("base_thickness_in") or w
        other = s.get("other_dimensions") or {}
        ref = "%s, %s. Nominal dimensions, not for construction." % (maker, s["detail"])
        cover = s.get("frame_cover_or_grate") or {}
        if s.get("plan_shape") == "round" and s.get("inside_diameter_in"):
            dia = s["inside_diameter_in"]
            od = dia + 2 * w
            tops = []
            for v in s.get("variants") or [{"label": "", "cone": s.get("cone")}]:
                c = v.get("cone") or {}
                h = c.get("height_in")
                if isinstance(h, str): h = float(re.findall(r"[\d.]+", h)[0])
                kind = c.get("type")
                if kind in ("eccentric", "concentric") and h:
                    tops.append(("%s cone" % kind, {"name": '%d" %s cone, %d" tall' % (dia, kind, h), "shape": "cone", "length": od, "top": (c.get("top_opening_in") or 24) + 2 * w, "height": h, "wall": w}))
                elif kind == "flat top":
                    t = h or s.get("top_slab_thickness_in") or 8
                    tops.append(("flat top", {"name": '%d" flat top, %g" thick' % (dia, t), "shape": "cylinder", "length": od, "height": t}))
            seen_tops = set()
            for label, top in tops:
                if label in seen_tops: continue
                seen_tops.add(label)
                name = '%d" manhole, %s' % (dia, label)
                if name in done: continue
                done.add(name)
                parts.append({"name": name, "category": "Manhole", "description": ref, "sump": 0,
                              "ports": [port("Out", "out", 0, depth=72), port("In", "in", 180, depth=72)],
                              "stack": [{"name": '24" frame and cover', "shape": "frame", "length": 30, "height": 7, "material": "Cast iron"}, top,
                                        {"name": '%d" riser' % dia, "shape": "cylinder", "length": od, "height": 48, "wall": w, "stretches": True},
                                        {"name": '%d" base' % dia, "shape": "cylinder", "length": od, "height": base}]})
            continue
        L, W = s.get("inside_length_in"), s.get("inside_width_in")
        if not L or not W or s["name"] in done: continue
        done.add(s["name"])
        ol, ow = L + 2 * w, W + 2 * w
        cat = s["category"] if s["category"] in ("Catch Basin", "Inlet", "Manhole") else "Junction Box"
        riser = {"name": "%dx%d riser" % (W, L), "shape": "box", "length": ol, "width": ow, "height": 36, "wall": w, "stretches": True}
        slab = {"name": "%dx%d base" % (W, L), "shape": "slab", "length": ol, "width": ow, "height": base}
        if cat == "Manhole":
            t = s.get("top_slab_thickness_in") or 14
            stack = [{"name": '24" frame and cover', "shape": "frame", "length": 30, "height": 7, "material": "Cast iron"},
                     {"name": "Transition top, %g\" thick" % t, "shape": "slab", "length": ol, "width": ow, "height": t}, riser, slab]
        elif cat == "Inlet" or "curb" in s["name"].lower():
            top_h = next((inches(v) for k, v in other.items() if "top" in k and "height" in k and inches(v)), None) or s.get("top_slab_thickness_in") or 8
            stack = [{"name": "Curb top, %g\" high" % top_h, "shape": "slab", "length": ol, "width": ow, "height": top_h}, riser, slab]
        elif s.get("top_slab_thickness_in"):
            t = s["top_slab_thickness_in"]
            stack = [{"name": "Lid, %g\" thick" % t, "shape": "slab", "length": ol, "width": ow, "height": t}, riser, slab]
        else:
            stack = [{"name": "%dx%d grate" % (W, L), "shape": "grate", "length": L, "width": W, "height": 2, "material": "Galvanized steel"}, riser, slab]
        note = cover.get("size_in")
        parts.append({"name": s["name"][0].upper() + s["name"][1:], "category": cat, "description": ref + (" Cover or grate: %s." % note if note else ""), "sump": 6,
                      "ports": [port("Out", "out", 0, depth=48)], "stack": stack})
    return {"name": "Precast drainage structures and manholes", "unit": "inch",
            "description": "Catch basins, curb and drop inlets and manholes from %s precast catalog sheets (drainage structures, sanitary sewer). Dimensions are the catalog's nominal ones; risers stretch to the depth drawn." % maker,
            "parts": unique(parts)}


def tank_solids(length, width, height, outlet_h, top_slab, risers=2, wall=0.0):
    """A tank on its outlet: origin at the outlet invert, flow along x. The body below, its top slab, and
    24 in access risers a nominal 12 in tall."""
    z0 = -outlet_h
    body_top = z0 + height - (top_slab or 0)
    out = [box((-length / 2, -width / 2, z0), (length / 2, width / 2, body_top), wall, "Precast concrete")]
    if top_slab: out.append(box((-length / 2, -width / 2, body_top), (length / 2, width / 2, z0 + height), 0, "Precast concrete"))
    xs = [0.0] if risers == 1 else [-length / 4, length / 4]
    for x in xs: out.append(cyl((x, 0, z0 + height), (x, 0, z0 + height + 12), 14, 2, "Precast concrete"))
    return out


def wastewater_structures():
    d = load("structures-septic-wastewater.json")
    maker = (d.get("source") or {}).get("agency") or "the precast catalog"
    maker = maker.split(",")[0]
    parts = []
    for s in d.get("structures", []):
        name = s["name"]
        low = name.lower()
        if "interceptor" in low or "clarifier" in low or "sand trap" in low:
            cat = "Interceptor"
            ifc = "IFCINTERCEPTORTYPE.GREASE" if "grease" in low else "IFCINTERCEPTORTYPE.USERDEFINED:" + ("Clarifier" if "clarifier" in low else "Sand trap")
        elif "tank" in low or "springwell" in low:
            cat, ifc = "Tank", "IFCTANKTYPE.USERDEFINED:" + ("Septic tank" if "septic" in low or "processing" in low else "Dosing tank" if "dosing" in low else "Springwell" if "springwell" in low else "Holding tank")
        elif "distribution box" in low or "sample box" in low:
            cat, ifc = "Junction Box", "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.INSPECTIONCHAMBER"
        elif s["category"] == "Manhole":
            cat, ifc = "Manhole", None
        else:
            continue
        ref = "%s, %s. Nominal dimensions, not for construction." % (maker, s["detail"])
        kind = re.sub(r"^[\d\s/,]+gal\s+", "", name)
        kind = re.sub(r"\s*\(.*?\)", "", kind).replace("precast concrete ", "").replace("precast ", "").strip()
        ports = [port("In", "in", 180), port("Out", "out", 0)]
        variants = [v for v in (s.get("variants") or []) if v.get("outside_length_in") and v.get("outside_width_in") and v.get("outside_height_in")]
        if variants:
            for v in variants:
                label = str(v.get("label", "")).lower()
                traffic = "non-traffic" if "non" in label else ("traffic" if "traffic" in label else "")
                gal = v.get("capacity_gal")
                H = float(v["outside_height_in"])
                out_h = float(v.get("outlet_height_in") or H * 0.75)
                n = "%s gal %s" % ("{:,}".format(int(gal)).replace(",", "") if gal else "", kind)
                if traffic and traffic not in n: n += ", " + traffic
                desc = ref + " Outside %g x %g x %g in" % (v["outside_length_in"], v["outside_width_in"], H)
                if v.get("inlet_height_in"): desc += "; inlet %g in and outlet %g in above the bottom" % (v["inlet_height_in"], out_h)
                if v.get("weight_lb"): desc += "; %s lb" % "{:,}".format(int(v["weight_lb"]))
                parts.append({"name": n.strip(), "category": cat, "ifc": ifc, "mount": "pipe", "description": desc + ". Risers are drawn 12 in tall.", "ports": ports,
                              "solids": tank_solids(float(v["outside_length_in"]), float(v["outside_width_in"]), H, out_h, v.get("top_slab_thickness_in"))})
            continue
        w = s.get("wall_thickness_in")
        if s.get("plan_shape") == "round" and s.get("inside_diameter_in") and w:
            dia = s["inside_diameter_in"]
            od = dia + 2 * w
            parts.append({"name": name[0].upper() + name[1:], "category": cat, "ifc": ifc, "description": ref, "sump": 0, "ports": ports,
                          "stack": [{"name": '%d" lid' % dia, "shape": "slab", "length": od, "width": od, "height": 4},
                                    {"name": '%d" riser' % dia, "shape": "cylinder", "length": od, "height": 24, "wall": w, "stretches": True},
                                    {"name": '%d" base' % dia, "shape": "cylinder", "length": od, "height": w}]})
        elif s.get("inside_length_in") and s.get("inside_width_in") and s.get("inside_height_in") and w:
            L, W, H = s["inside_length_in"] + 2 * w, s["inside_width_in"] + 2 * w, s["inside_height_in"] + 2 * w
            parts.append({"name": name[0].upper() + name[1:], "category": cat, "ifc": ifc, "mount": "pipe", "description": ref + " Outside %g x %g x %g in from the inside dimensions and wall." % (L, W, H), "ports": ports,
                          "solids": tank_solids(L, W, H, H * 0.75, w, risers=1, wall=w)})
    return {"name": "Precast septic and wastewater tanks", "unit": "inch",
            "description": "Septic, holding, dosing and processing tanks, grease and sand interceptors, clarifiers and distribution boxes from %s precast catalog sheets (septic system, waste water). Tanks sit on their outlet invert; outside dimensions are the catalog's." % maker,
            "parts": unique(parts)}



# --- Polyethylene gas ---------------------------------------------------------------------------------------

GASFIT = load("fittings-gas-conduit.json").get("fittings", [])


def fit(rows, family, kind=None):
    return [r for r in rows if family.lower() in r["family"].lower() and (kind is None or r["kind"].lower().startswith(kind.lower()))]


def dim(r, *names, default=None):
    d = r.get("dims") or {}
    for n in names:
        v = d.get(n)
        if isinstance(v, (int, float)): return float(v)
    return default


def src(r):
    family = re.sub(r"\s*\(.*", "", r["family"])
    return family + ("; " + r["standard"] if r.get("standard") else "") + (". Table not checked against a source." if r.get("verified") is False else ".")


def gas():
    lib = {"name": "Polyethylene gas pipe and fittings", "unit": "inch",
           "description": "ASTM D2513 polyethylene gas pipe (MDPE PE2708 yellow, HDPE PE4710) in IPS and CTS sizes, with butt-fusion, socket-fusion and electrofusion fittings, PE ball valves, transition fittings, anodeless risers and a gas valve box. Dimensions from manufacturers' tables; where a table gives none, the part is left out."}
    pipes = []
    for fam, label, mat in (("PE gas pipe MDPE PE2708", "PE2708 gas", "MDPE PE2708 (yellow)"), ("PE gas pipe HDPE PE4710", "PE4710 gas", "HDPE PE4710")):
        for system in ("IPS", "CTS"):
            rows = [r for r in CONDUIT if r.get("family") == fam and r.get("size_system") == system]
            best = {}
            for r in rows:
                n = float(r["nominal_in"])
                # One wall per size: SDR 11 where it is made, else the first listed.
                if n not in best or ("11" in str(r.get("dr_or_schedule")) and "11.5" not in str(r.get("dr_or_schedule")) and "11" not in str(best[n].get("dr_or_schedule")).replace("11.5", "")): best[n] = r
            for n in sorted(best):
                r = best[n]
                p = pipe(r, "%s %s" % (system, label), "Gas", mat, note=str(r.get("dr_or_schedule")))
                pipes.append(p)
                if system == "IPS": OD[("PE IPS", n)] = (float(r["od_in"]), float(r["min_wall_in"]))
    lib["pipes"] = pipes
    parts = []
    mat = "PE2708 polyethylene (gas)"
    for r in fit(GASFIT, "butt-fusion"):
        n, kind = float(r["nominal_in"]), r["kind"].lower()
        od = dim(r, "od_in", "run_od_in", "F_od", default=OD.get(("PE IPS", n), (n, 0))[0])
        wall = dim(r, "wall_in", "large_wall_in", default=od / 11)
        zc = od / 2 - wall
        name = '%s IPS SDR 11 butt-fusion %s' % (size(n), r["kind"].replace(" degree", "°"))
        base = {"category": "Fitting", "mount": "pipe", "description": src(r)}
        if "elbow" in kind:
            ang = 90 if "90" in kind else 45
            leg = dim(r, "center_to_end_in", "A")
            if not leg: continue
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.BEND", ports=[port("A", "in", 180, size(n)), port("B", "out", ang, size(n))], solids=bend(ang, od, leg, zc, wall, mat)))
        elif kind == "tee":
            leg = dim(r, "center_to_end_in", "B")
            if not leg: continue
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.JUNCTION", ports=[port("A", "in", 180, size(n)), port("B", "out", 0, size(n)), port("Branch", "out", 90, size(n))], solids=tee(od, leg, zc, wall, mat)))
        elif kind == "reducing tee":
            b = float(r["branch_or_reduced_in"])
            run, bod, z = dim(r, "overall_run_length_in", "L"), dim(r, "branch_od_in", "d"), dim(r, "center_to_branch_end_in", "Z")
            if not run or not bod or not z: continue
            parts.append(dict(base, name='%s x %s IPS SDR 11 butt-fusion reducing tee' % (size(n), size(b)), ifc="IFCPIPEFITTINGTYPE.JUNCTION",
                              ports=[port("A", "in", 180, size(n)), port("B", "out", 0, size(n)), port("Branch", "out", 90, size(b))], solids=tee(od, run / 2, zc, wall, mat, branch_od=bod, branch_leg=z)))
        elif kind == "reducer":
            b = float(r["branch_or_reduced_in"])
            L, small = dim(r, "overall_length_in", "A"), dim(r, "small_od_in", "E_od")
            if not L or not small: continue
            parts.append(dict(base, name='%s x %s IPS SDR 11 butt-fusion reducer' % (size(n), size(b)), ifc="IFCPIPEFITTINGTYPE.TRANSITION",
                              ports=[port("A", "in", 180, size(n)), port("B", "out", 0, size(b))], solids=reducer(od, small, L, zc, wall, mat)))
        elif "cap" in kind:
            L = dim(r, "overall_length_in", "A")
            if L: parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.OBSTRUCTION", ports=[port("A", "in", 180, size(n))], solids=[cyl((-L, 0, zc), (0, 0, zc), od / 2, 0, mat)]))
    for r in fit(GASFIT, "socket-fusion"):
        n, kind = float(r["nominal_in"]), r["kind"].lower()
        od, wall = OD.get(("PE IPS", n), (n * 1.2, n * 0.11))
        zc = od / 2 - wall
        hub, depth = dim(r, "B", "od_in", default=od * 1.35), dim(r, "A", default=od * 0.6)
        name = '%s IPS socket-fusion %s' % (size(n), r["kind"].replace(" degree", "°"))
        base = {"category": "Fitting", "mount": "pipe", "description": src(r)}
        if "elbow" in kind and dim(r, "C"):
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.BEND", ports=[port("A", "in", 180, size(n)), port("B", "out", 90, size(n))], solids=bend(90, hub, dim(r, "C"), zc, (hub - od) / 2 + wall, mat)))
        elif kind == "tee" and dim(r, "overall_run_length_in", "D"):
            leg = dim(r, "overall_run_length_in", "D") / 2
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.JUNCTION", ports=[port("A", "in", 180, size(n)), port("B", "out", 0, size(n)), port("Branch", "out", 90, size(n))], solids=tee(hub, leg, zc, (hub - od) / 2 + wall, mat)))
        elif kind == "coupling" and dim(r, "overall_length_in"):
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.CONNECTOR", ports=[port("A", "in", 180, size(n)), port("B", "out", 0, size(n))], solids=straight(hub, dim(r, "overall_length_in"), zc, (hub - od) / 2, mat)))
        elif "cap" in kind and dim(r, "overall_length_in"):
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.OBSTRUCTION", ports=[port("A", "in", 180, size(n))], solids=[cyl((-dim(r, "overall_length_in"), 0, zc), (0, 0, zc), hub / 2, 0, mat)]))
        elif kind == "reducer" and dim(r, "overall_length_in"):
            b = float(r["branch_or_reduced_in"])
            parts.append(dict(base, name='%s x %s IPS socket-fusion reducer' % (size(n), size(b)), ifc="IFCPIPEFITTINGTYPE.TRANSITION", ports=[port("A", "in", 180, size(n)), port("B", "out", 0, size(b))],
                              solids=reducer(dim(r, "B", default=hub), dim(r, "D", default=hub * 0.8), dim(r, "overall_length_in"), zc, wall, mat)))
    for r in fit(GASFIT, "electrofusion coupling"):
        n = float(r["nominal_in"])
        od, wall = OD.get(("PE IPS", n), (dim(r, "bore_id_in", default=n), n * 0.1))
        if not dim(r, "od_in") or not dim(r, "overall_length_in"): continue
        parts.append({"name": '%s IPS electrofusion coupling' % size(n), "category": "Fitting", "ifc": "IFCPIPEFITTINGTYPE.CONNECTOR", "mount": "pipe", "description": src(r),
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))], "solids": straight(dim(r, "od_in"), dim(r, "overall_length_in"), od / 2 - wall, (dim(r, "od_in") - od) / 2, mat)})
    done = set()
    for r in fit(GASFIT, "ball valve"):
        n = float(r["nominal_in"])
        L, H = dim(r, "overall_length_in"), dim(r, "overall_height_in")
        maker = "Kerotest Polyball" if "kerotest" in r["family"].lower() else "PE"
        name = '%s IPS %s ball valve' % (size(n), maker)
        if not L or not H or name in done: continue
        done.add(name)
        od, wall = OD.get(("PE IPS", n), (n * 1.1, n * 0.1))
        zc = od / 2 - wall
        body = od * 1.7
        parts.append({"name": name, "category": "Valve", "ifc": "IFCVALVETYPE.ISOLATING", "mount": "pipe", "description": src(r) + " Body drawn in proportion; length and height from the table.",
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))],
                      "solids": [cyl((-L / 2, 0, zc), (L / 2, 0, zc), od / 2, 0, mat), cyl((-body * 0.6, 0, zc), (body * 0.6, 0, zc), body / 2, 0, mat),
                                 cyl((0, 0, zc), (0, 0, zc - od / 2 + H - 2), od * 0.3, 0, mat), box((-1, -1, zc - od / 2 + H - 2), (1, 1, zc - od / 2 + H), 0, "Steel")]})
    done = set()
    for r in fit(GASFIT, "transition fitting"):
        n, L = float(r["nominal_in"]), dim(r, "overall_length_in")
        od = dim(r, "pe_od_in")
        name = '%s PE x steel transition fitting%s' % (size(n), ", stab end" if "stab" in r["kind"].lower() else "")
        if not L or not od or name in done: continue
        done.add(name)
        wall = dim(r, "pe_wall_in", default=od / 11)
        zc = od / 2 - wall
        parts.append({"name": name, "category": "Fitting", "ifc": "IFCPIPEFITTINGTYPE.TRANSITION", "mount": "pipe", "description": src(r),
                      "ports": [port("PE", "in", 180, size(n)), port("Steel", "out", 0, size(n))],
                      "solids": [cyl((-L / 2, 0, zc), (0, 0, zc), od / 2, wall, mat), cyl((0, 0, zc), (L / 2, 0, zc), od / 2, 0, "Steel"), cyl((-1.5, 0, zc), (1.5, 0, zc), od * 0.75, 0, "Steel")]})
    done = set()
    for r in fit(GASFIT, "anodeless meter riser"):
        n = float(r["nominal_in"])
        od, v, h = dim(r, "pe_od_in"), dim(r, "vertical_length_in"), dim(r, "horizontal_length_in")
        name = '%s anodeless meter riser, %g x %g' % (size(n), v or 0, h or 0)
        if not od or not v or not h or name in done: continue
        done.add(name)
        zc, rb = od / 2, 6.0
        parts.append({"name": name, "category": "Riser", "ifc": "IFCPIPEFITTINGTYPE.TRANSITION", "mount": "pipe", "description": src(r) + " The casing is drawn at the pipe's size (its diameter is not published).",
                      "ports": [port("Service", "in", 180, size(n))],
                      "solids": [cyl((-h, 0, zc), (-rb, 0, zc), od / 2, 0, mat), elbow((-rb, 0, zc + rb), (-rb, 0, zc), [0, -1, 0], 90, od / 2 + 0.2, 0, "Steel"),
                                 cyl((0, 0, zc + rb), (0, 0, zc + v), od / 2 + 0.2, 0, "Steel")]})
    for r in fit(GASFIT, "Gas valve / curb box"):
        shaft = dim(r, "shaft_id_in", default=5.25)
        parts.append({"name": 'Gas valve box, %g" shaft' % shaft, "category": "Valve", "ifc": "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.VALVECHAMBER", "description": src(r) + " Lid marked GAS.",
                      "stack": [{"name": "Lid", "shape": "frame", "length": shaft + 2.5, "height": 1.5, "material": "Cast iron"},
                                {"name": 'Shaft %g"' % shaft, "shape": "cylinder", "length": shaft + 0.75, "height": 24, "wall": 0.375, "material": "Cast iron", "stretches": True}]})
        break
    lib["parts"] = unique(parts)
    return lib


# --- Electrical and telecom conduit -------------------------------------------------------------------------

def conduit():
    lib = {"name": "Underground electrical and telecom conduit", "unit": "inch",
           "description": "PVC Schedule 40 and 80 conduit (NEMA TC-2), utility duct (TC-6 & 8: EB and DB), HDPE conduit and innerduct, and rigid galvanized steel, with elbows and sweeps, couplings, end bells and adapters, handholes and pull boxes, vaults, transformer pads and ground rods. Box walls are drawn 1 in thick where the maker gives only nominal sizes."}
    pipes = []
    pvc = "PVC conduit"
    pipes += family_pipes(CONDUIT, "PVC conduit Schedule 40", "PVC Sch 40 conduit", "Electrical", "PVC Sch 40 conduit")
    pipes += family_pipes(CONDUIT, "PVC conduit Schedule 80", "PVC Sch 80 conduit", "Electrical", "PVC Sch 80 conduit")
    for t in ("DB-120", "DB-100", "DB-60", "EB-35", "EB-20"):
        pipes += family_pipes(CONDUIT, "PVC utility duct Type " + t, "PVC %s duct" % t, "Electrical", "PVC %s utility duct" % t, note="direct burial" if t.startswith("DB") else "concrete encased")
    for t in ("SDR 13.5", "SDR 11", "Schedule 40", "Schedule 80"):
        short = t.replace("Schedule", "Sch")
        pipes += family_pipes(CONDUIT, "HDPE conduit " + t, "HDPE %s conduit" % short, "Electrical", "HDPE %s conduit" % short)
    pipes += family_pipes(CONDUIT, "Rigid galvanized steel conduit (RGS/RMC)", "RGS conduit", "Electrical", "Rigid galvanized steel", n=0.012)
    pipes += family_pipes(CONDUIT, "PVC-coated rigid galvanized steel conduit", "PVC-coated RGS conduit", "Electrical", "PVC-coated rigid galvanized steel", n=0.012)
    for t in ("SDR 13.5", "SDR 11"):
        pipes += family_pipes(CONDUIT, "HDPE innerduct " + t, "HDPE %s innerduct" % t, "Telecom", "HDPE %s innerduct" % t)
    lib["pipes"] = pipes
    parts = []
    def od_of(n, key="PVC Sch 40 conduit"): return OD.get((key, float(n)), (float(n) * 1.12, float(n) * 0.06))
    for r in fit(GASFIT, "PVC conduit elbow, standard radius") + fit(GASFIT, "PVC conduit special-radius elbow") + fit(GASFIT, "PVC utility duct special-radius elbow"):
        n = float(r["nominal_in"])
        ang, rad = dim(r, "angle_deg"), dim(r, "radius_in", "radius_min_in", "R")
        if not ang or not rad: continue
        duct = "utility duct" in r["family"]
        od, wall = od_of(n, "PVC DB-120 duct" if duct else "PVC Sch 40 conduit")
        tail = dim(r, "straight_end_min_in", "S_min", default=2.0)
        leg = rad * math.tan(math.radians(ang) / 2) + tail
        standard = "standard radius" in r["kind"]
        name = '%s PVC %s %g° %s, %g" radius' % (size(n), "DB duct" if duct else "Sch 40", ang, "elbow" if standard else "sweep", rad)
        parts.append({"name": name, "category": "Fitting", "ifc": "IFCCABLECARRIERFITTINGTYPE.BEND", "mount": "pipe", "description": src(r) + " Straight ends are the table's minimum.",
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", ang, size(n))], "solids": bend(ang, od, leg, od / 2 - wall, wall, pvc, radius=rad)})
    for r in fit(GASFIT, "PVC conduit coupling"):
        n = float(r["nominal_in"]); od, wall = od_of(n)
        if dim(r, "od_in") and dim(r, "overall_length_in"):
            parts.append({"name": '%s PVC Sch 40 conduit coupling' % size(n), "category": "Fitting", "ifc": "IFCCABLECARRIERFITTINGTYPE.NOTDEFINED", "mount": "pipe", "description": src(r),
                          "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))], "solids": straight(dim(r, "od_in"), dim(r, "overall_length_in"), od / 2 - wall, (dim(r, "od_in") - od) / 2, pvc)})
    for r in fit(GASFIT, "PVC end bell"):
        n = float(r["nominal_in"]); od, wall = od_of(n)
        L, mouth, body = dim(r, "overall_length_in", "L"), dim(r, "bell_mouth_dia_in", "SD"), dim(r, "body_od_in", "OD")
        if L and mouth and body:
            parts.append({"name": '%s PVC end bell' % size(n), "category": "Fitting", "ifc": "IFCCABLECARRIERFITTINGTYPE.NOTDEFINED", "mount": "pipe", "description": src(r),
                          "ports": [port("A", "in", 180, size(n))], "solids": [cone((-L, 0, od / 2 - wall), (0, 0, od / 2 - wall), body / 2, mouth / 2, (body - od) / 2 + wall, pvc)]})
    for r in fit(GASFIT, "PVC male terminal adapter"):
        n = float(r["nominal_in"]); od, wall = od_of(n)
        L, big = dim(r, "overall_length_in", "L_overall_length"), dim(r, "od_max_in")
        if L and big:
            parts.append({"name": '%s PVC male terminal adapter' % size(n), "category": "Fitting", "ifc": "IFCCABLECARRIERFITTINGTYPE.NOTDEFINED", "mount": "pipe", "description": src(r),
                          "ports": [port("A", "in", 180, size(n))], "solids": straight(big, L, od / 2 - wall, (big - od) / 2 + wall, pvc)})
    def handhole(name, L, W, D, material, desc, ifc="IFCJUNCTIONBOXTYPE.POWER", cover=2.0, wall=1.0):
        return {"name": name, "category": "Pull Box", "ifc": ifc, "description": desc,
                "stack": [{"name": "Cover %gx%g" % (W, L), "shape": "slab", "length": L, "width": W, "height": cover, "material": material},
                          {"name": "Box %gx%gx%g" % (W, L, D), "shape": "box", "length": L, "width": W, "height": D, "wall": wall, "material": material}]}
    done = set()
    for r in fit(GASFIT, "Polymer concrete handhole box"):
        W, L, D = dim(r, "nominal_width_in"), dim(r, "nominal_length_in"), dim(r, "depth_in")
        tier = (r.get("dims") or {}).get("tier")
        name = "Polymer concrete handhole %gx%gx%g, Tier %s" % (W or 0, L or 0, D or 0, tier)
        if not W or not L or not D or name in done: continue
        done.add(name)
        parts.append(handhole(name, L, W, D, "Polymer concrete", src(r) + " Nominal size; ANSI/SCTE 77 Tier %s." % tier))
    for r in fit(GASFIT, "Precast concrete pull box") + fit(GASFIT, "Caltrans pull box"):
        W, L, D = dim(r, "nominal_width_in"), dim(r, "nominal_length_in"), dim(r, "depth_in")
        model = (r.get("dims") or {}).get("model") or r.get("model") or ""
        caltrans = "caltrans" in r["family"].lower()
        name = ("Caltrans pull box" if caltrans else "Concrete pull box") + (" " + str(model) if model else "") + " %gx%gx%g" % (W or 0, L or 0, D or 0)
        if not W or not L or not D or name in done: continue
        done.add(name)
        parts.append(handhole(name, L, W, D, "Precast concrete", src(r) + " Nominal size.", wall=1.5))
    for r in fit(GASFIT, "Precast concrete utility / electrical vault"):
        iw, il = dim(r, "inside_width_in"), dim(r, "inside_length_in")
        ol, ow, oh = dim(r, "listed_length_in"), dim(r, "listed_width_in"), dim(r, "listed_height_in")
        if not (iw and il and ol and ow and oh): continue
        name = "Precast electrical vault %g x %g ft inside" % (iw / 12, il / 12)
        if name in done: continue
        done.add(name)
        wall = max((ow - iw) / 2, 4)
        parts.append({"name": name, "category": "Vault", "ifc": "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.MANHOLE", "description": src(r) + " Outside %g x %g x %g in as listed." % (ol, ow, oh),
                      "stack": [{"name": '30" frame and cover', "shape": "frame", "length": 34, "height": 6, "material": "Cast iron"},
                                {"name": "Top", "shape": "slab", "length": ol, "width": ow, "height": wall},
                                {"name": "Vault", "shape": "box", "length": ol, "width": ow, "height": oh - 2 * wall, "wall": wall},
                                {"name": "Floor", "shape": "slab", "length": ol, "width": ow, "height": wall}]})
    for r in fit(GASFIT, "transformer"):
        d = r.get("dims") or {}
        if d.get("nominal_top_in") and d.get("height_in"):
            a, b = d["nominal_top_in"]; h = d["height_in"]
            parts.append({"name": "Single-phase transformer box pad %gx%gx%g" % (a, b, h), "category": "Equipment Pad", "description": src(r),
                          "solids": [box((-b / 2, -a / 2, -h + 3), (b / 2, a / 2, 3), 1.0, "Fiberglass")]})
        elif d.get("exterior_in"):
            L, W, H = d["exterior_in"]
            wall = (L - (d.get("interior_in") or [L - 12])[0]) / 2
            parts.append({"name": "Three-phase transformer pad vault %gx%gx%g" % (L, W, H), "category": "Equipment Pad", "description": src(r),
                          "solids": [box((-L / 2, -W / 2, -H + 4), (L / 2, W / 2, 4), wall, "Precast concrete")]})
    for r in fit(GASFIT, "Ground rod"):
        dia, L = dim(r, "actual_diameter_in", "nominal_diameter_in"), dim(r, "length_in")
        if dia and L:
            parts.append({"name": 'Ground rod %s x %g ft' % (size(float(r["nominal_in"])), L / 12), "category": "Other", "ifc": "IFCDISCRETEACCESSORYTYPE.USERDEFINED:Ground rod", "description": src(r),
                          "solids": [cyl((0, 0, -L - 6), (0, 0, -6), dia / 2, 0, "Steel")]})
    lib["parts"] = unique(parts)
    return lib



# --- PVC pressure pipe, C900 and ductile iron water, fire water ---------------------------------------------

PFIT = load("fittings-pressure.json").get("fittings", [])
DI = "Ductile iron"


def pvc_schedule(sched):
    fam = "PVC Schedule %d" % sched
    label = "PVC Sch %d" % sched
    lib = {"name": "PVC Schedule %d pressure pipe and fittings" % sched, "unit": "inch",
           "description": "ASTM D1785 Schedule %d PVC pressure pipe, 1/2 in and up, with ASTM %s socket fittings: tees, 90 and 45 elbows, couplings, reducers, bushings, male adapters, caps and unions. Pipe dimensions from the standard's table; fitting dimensions from a manufacturer's table." % (sched, "D2466" if sched == 40 else "D2467")}
    lib["pipes"] = family_pipes(PRESSURE, fam, label, "Water", "PVC Sch %d" % sched, key=label)
    parts = []
    mat = "PVC"
    def od_of(n): return OD.get((label, float(n)), (float(n) * 1.15, float(n) * 0.08))
    for r in fit(PFIT, fam + " socket fittings"):
        n, kind = float(r["nominal_in"]), r["kind"].lower()
        od, wall = od_of(n)
        zc = od / 2 - wall
        hub = dim(r, "body_od", "M1_socket_hub_od", default=od * 1.2)
        thick = (hub - od) / 2 + wall
        H = dim(r, "H_center_to_end")
        L = dim(r, "overall_length")
        base = {"category": "Fitting", "mount": "pipe", "description": src(r)}
        nm = '%s %s ' % (size(n), label)
        a, b = port("A", "in", 180, size(n)), port("B", "out", 0, size(n))
        if kind == "tee" and (H or L):
            parts.append(dict(base, name=nm + "tee", ifc="IFCPIPEFITTINGTYPE.JUNCTION", ports=[a, b, port("Branch", "out", 90, size(n))], solids=tee(hub, H or L / 2, zc, thick, mat)))
        elif kind in ("90 elbow", "45 elbow") and H:
            ang = int(kind[:2])
            parts.append(dict(base, name=nm + "%d° elbow" % ang, ifc="IFCPIPEFITTINGTYPE.BEND", ports=[a, port("B", "out", ang, size(n))], solids=bend(ang, hub, H, zc, thick, mat)))
        elif kind == "coupling" and L:
            parts.append(dict(base, name=nm + "coupling", ifc="IFCPIPEFITTINGTYPE.CONNECTOR", ports=[a, b], solids=straight(hub, L, zc, thick, mat)))
        elif kind == "reducer coupling" and L:
            m = float(r["branch_or_reduced_in"])
            parts.append(dict(base, name='%s x %s %s reducer coupling' % (size(n), size(m), label), ifc="IFCPIPEFITTINGTYPE.TRANSITION", ports=[a, port("B", "out", 0, size(m))],
                              solids=reducer(hub, dim(r, "M1_small_end_od", default=od_of(m)[0] * 1.2), L, zc, wall, mat)))
        elif kind.startswith("reducer bushing") and L:
            m = float(r["branch_or_reduced_in"])
            parts.append(dict(base, name='%s x %s %s reducer bushing' % (size(n), size(m), label), ifc="IFCPIPEFITTINGTYPE.TRANSITION", ports=[a, port("B", "out", 0, size(m))],
                              solids=straight(od, L, zc, (od - od_of(m)[0]) / 2, mat)))
        elif kind.startswith("male adapter") and L:
            parts.append(dict(base, name=nm + "male adapter", ifc="IFCPIPEFITTINGTYPE.TRANSITION", ports=[a, b], solids=straight(hub, L, zc, thick, mat)))
        elif kind == "cap" and L:
            parts.append(dict(base, name=nm + "cap", ifc="IFCPIPEFITTINGTYPE.OBSTRUCTION", ports=[a], solids=[cyl((-L, 0, zc), (0, 0, zc), hub / 2, 0, mat)]))
        elif kind.startswith("union") and L:
            nut = dim(r, "nut_od", default=hub * 1.3)
            parts.append(dict(base, name=nm + "union", ifc="IFCPIPEFITTINGTYPE.CONNECTOR", ports=[a, b], solids=straight(hub, L, zc, thick, mat) + [cyl((-L * 0.18, 0, zc), (L * 0.18, 0, zc), nut / 2, (nut - hub) / 2, mat)]))
    lib["parts"] = unique(parts)
    return lib


def mj():
    """Mechanical joint bells by size: (outside diameter over the gland, socket depth)."""
    out = {}
    for r in fit(PFIT, "Ductile iron MJ compact fittings", "MJ gland"):
        out[float(r["nominal_in"])] = (dim(r, "K1_bell_flange_od", "body_od", default=0), dim(r, "B_socket_depth", default=2.5))
    return out


def c153(parts, service_od):
    """AWWA C153 compact mechanical joint fittings. The table's centre-to-end and laying lengths are to the
    socket bottoms; the bells beyond them are drawn at the gland's diameter and the socket's depth."""
    bells = mj()
    def od_of(n): return service_od.get(float(n), (float(n) * 1.1, 0.4))[0]
    def bell(n): return bells.get(float(n), (od_of(n) + 4.5, 2.5))
    for r in fit(PFIT, "Ductile iron MJ compact fittings"):
        n, kind = float(r["nominal_in"]), r["kind"].lower()
        m = r.get("branch_or_reduced_in")
        od = od_of(n)
        wall = dim(r, "T_wall", "T_wall_run", "T_wall_large", default=0.4)
        zc = od / 2 - wall
        hub, depth = bell(n)
        base = {"category": "Fitting", "mount": "pipe", "description": src(r) + (" %g lb." % r["weight_lb"] if r.get("weight_lb") else "")}
        a, b = port("A", "in", 180, size(n)), port("B", "out", 0, size(n))
        nm = size(n) + " MJ "
        if "bend" in kind and dim(r, "A_center_to_end") is not None:
            ang = {"90": 90, "45": 45, "22": 22.5, "11": 11.25}[kind[:2]]
            parts.append(dict(base, name=nm + "%g° bend" % ang, ifc="IFCPIPEFITTINGTYPE.BEND", ports=[a, port("B", "out", ang, size(n))],
                              solids=bend(ang, od, dim(r, "A_center_to_end") + depth, zc, wall, DI, hub, depth)))
        elif kind in ("tee", "reducing tee", "cross") or kind.startswith("hydrant tee"):
            H, J = dim(r, "H_run_center_to_end"), dim(r, "J3_branch_center_to_swivel_end", "J_branch_center_to_end", "J_branch_center_to_end_mj")
            if H is None or J is None: continue
            bn = float(m) if m else n
            bhub, bdepth = bell(bn)
            swivel = kind.startswith("hydrant")
            name = ('%s x %s MJ ' % (size(n), size(bn)) if bn != n or swivel else nm) + ("hydrant tee, swivel branch" if swivel else "cross" if kind == "cross" else "tee")
            ports = [a, b, port("Branch", "out", 90, size(bn))] + ([port("Branch 2", "out", 270, size(bn))] if kind == "cross" else [])
            parts.append(dict(base, name=name, ifc="IFCPIPEFITTINGTYPE.JUNCTION", ports=ports,
                              solids=tee(od, H + depth, zc, wall, DI, branch_od=od_of(bn), branch_leg=J + (0 if swivel else bdepth), hub_od=hub, hub_len=depth, branch_hub_od=bhub, cross=kind == "cross")))
        elif kind.startswith("reducer") and dim(r, "laying_length") is not None and m:
            sm = float(m)
            shub, sdepth = bell(sm)
            L = dim(r, "laying_length") + depth + sdepth
            parts.append(dict(base, name='%s x %s MJ reducer' % (size(n), size(sm)), ifc="IFCPIPEFITTINGTYPE.TRANSITION", ports=[a, port("B", "out", 0, size(sm))],
                              solids=reducer(od, od_of(sm), L, zc, wall, DI, hub, shub, max(depth, sdepth))))
        elif kind.startswith("solid sleeve") and dim(r, "overall_length"):
            parts.append(dict(base, name=nm + "solid sleeve, " + ("long" if "long" in kind else "short"), ifc="IFCPIPEFITTINGTYPE.CONNECTOR", ports=[a, b],
                              solids=straight(od + 2 * wall + 0.5, dim(r, "overall_length"), zc, wall + 0.25, DI) + hubs([(-dim(r, "overall_length") / 2, 0, 1, 0), (dim(r, "overall_length") / 2, 0, -1, 0)], od, zc, hub, 1.25, wall, DI)))
        elif kind.startswith("cap") or kind.startswith("plug"):
            cap = kind.startswith("cap")
            parts.append(dict(base, name=nm + ("cap" if cap else "plug"), ifc="IFCPIPEFITTINGTYPE.OBSTRUCTION", ports=[a],
                              description=base["description"] + " Its length is not in the table: drawn the depth of the socket.",
                              solids=[cyl((-depth - 1, 0, zc), (0, 0, zc), (hub if cap else od) / 2, 0, DI)]))
        elif ("adapter" in kind or kind.startswith("cutting-in") or kind.startswith("tapped tee")) and dim(r, "laying_length", "L"):
            L = dim(r, "laying_length", "L")
            label = re.sub(r"\s*\(.*", "", r["kind"])
            solids = straight(od, L + depth, zc, wall, DI) + hubs([(-(L + depth) / 2, 0, 1, 0)], od, zc, hub, depth, wall, DI)
            if kind.startswith("tapped"): solids.append(cyl((0, 0, zc), (0, 0, zc + od / 2 + 1.5), 2.0, 0, DI))
            parts.append(dict(base, name=nm + label, ifc="IFCPIPEFITTINGTYPE.TRANSITION" if "adapter" in kind else "IFCPIPEFITTINGTYPE.CONNECTOR", ports=[a, b], solids=solids))
        elif kind.startswith("hydrant ell") and dim(r, "A"):
            parts.append(dict(base, name=nm + "hydrant ell, 90°", ifc="IFCPIPEFITTINGTYPE.BEND", ports=[a, port("B", "out", 90, size(n))],
                              solids=bend(90, od, dim(r, "A"), zc, wall, DI, hub, depth, radius=dim(r, "R_radius"))))
        elif kind.startswith("mj gland") and dim(r, "body_od"):
            g = dim(r, "body_od")
            parts.append({"name": nm + "gland", "category": "Restraint", "ifc": "IFCDISCRETEACCESSORYTYPE.USERDEFINED:MJ gland", "mount": "pipe", "description": base["description"] + " %d bolts on a %g in circle." % (dim(r, "num_bolts", default=0), dim(r, "bolt_circle", default=0)),
                          "ports": [a], "solids": ring(od, (g - od) / 2, dim(r, "M_gland_thickness", default=1), zc, DI)})


def megalugs(parts, service_od):
    for r in fit(PFIT, "EBAA Iron MEGALUG"):
        n = float(r["nominal_in"])
        series = "1100" if "1100" in r["family"] else "2000PV"
        od = service_od.get(n, (n * 1.1, 0.4))[0]
        big, wide = dim(r, "overall_diameter"), dim(r, "D", "M", default=2)
        if not big: continue
        parts.append({"name": '%s Megalug %s joint restraint' % (size(n), series), "category": "Restraint", "ifc": "IFCDISCRETEACCESSORYTYPE.USERDEFINED:Joint restraint", "mount": "pipe",
                      "description": src(r) + " For %s; %d wedges." % ("ductile iron pipe" if series == "1100" else "C900 PVC pipe", dim(r, "num_wedges", default=0)) + (" %g lb." % r["weight_lb"] if r.get("weight_lb") else ""),
                      "ports": [port("A", "in", 180, size(n))], "solids": ring(od, (big - od) / 2 - 1.1, wide, od / 2 - 0.4, DI, lugs=int(dim(r, "num_wedges", default=0)))})


def valve_box_stack():
    return [{"name": 'Valve box lid', "shape": "frame", "length": 7.75, "height": 1.5, "material": "Cast iron"},
            {"name": 'Valve box shaft 5-1/4"', "shape": "cylinder", "length": 6.0, "height": 36, "wall": 0.375, "material": "Cast iron", "stretches": True}]


def gate_valves(parts, service_od, bells):
    for r in fit(PFIT, "Mueller A-2361"):
        n = float(r["nominal_in"])
        od = service_od.get(n, (n * 1.1, 0.4))[0]
        zc = od / 2 - 0.4
        L, A = dim(r, "laying_length"), dim(r, "A_centerline_to_top_of_operating_nut", "overall_height")
        if not L or not A: continue
        flanged = "fl" in str(r.get("joint", "")).lower()
        hub = dim(r, "flange_od") if flanged else bells.get(n, (od + 4.5, 2.5))[0]
        solids = gate_valve(od, L, A, zc, DI, hub, 1.2 if flanged else 2.5, flanged)
        joint = "flanged" if flanged else "MJ"
        desc = src(r) + " Laying length %g in, %g in from the centre line to the top of the operating nut; the body and bonnet are drawn in proportion." % (L, A)
        ports = [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))]
        parts.append({"name": '%s resilient wedge gate valve, %s' % (size(n), joint), "category": "Valve", "ifc": "IFCVALVETYPE.ISOLATING", "mount": "pipe", "description": desc, "ports": ports, "solids": solids})
        # The same valve under a valve box that reaches the rim: the box stops at the operating nut.
        parts.append({"name": '%s gate valve with valve box, %s' % (size(n), joint), "category": "Valve", "ifc": "IFCVALVETYPE.ISOLATING", "mount": "pipe", "sump": -(zc + A - 3),
                      "description": desc + " With a two-piece cast iron valve box, 5-1/4 in shaft, to grade.", "ports": ports, "solids": solids, "stack": valve_box_stack()})


def water():
    lib = {"name": "C900 and ductile iron water main", "unit": "inch",
           "description": "AWWA C900 PVC pressure pipe (DR 14, 18 and 25, cast-iron outside diameters), ductile iron pipe (AWWA C151) and HDPE DIPS, with AWWA C153 compact mechanical-joint fittings, MJ glands, Megalug joint restraints, resilient wedge gate valves with valve boxes, service saddles, corporation and curb stops, meter boxes and air valves. Pipe and fitting dimensions from manufacturers' tables."}
    pipes = []
    for dr in ("DR 18", "DR 14", "DR 25"):
        pipes += family_pipes(PRESSURE, "AWWA C900 PVC (CIOD)", "C900 %s" % dr.replace(" ", ""), "Water", "PVC C900 " + dr.replace(" ", ""), schedule=dr, key="C900")
    pipes += family_pipes(PRESSURE, "Ductile iron pipe", "DIP CL350", "Water", "Ductile iron CL350", schedule="350", n=0.012, note="cement-mortar lined", key="DI")
    pipes += family_pipes(PRESSURE, "Ductile iron pipe", "DIP CL250", "Water", "Ductile iron CL250", schedule="250", n=0.012, note="cement-mortar lined", key="DI250")
    pipes += family_pipes(PRESSURE, "HDPE DIPS (PE4710)", "HDPE DIPS DR11", "Water", "HDPE PE4710 DIPS DR11", key="DIPS")
    lib["pipes"] = pipes
    ci = {n: v for (k, n), v in OD.items() if k in ("DI", "DI250", "C900")}
    parts = []
    c153(parts, ci)
    megalugs(parts, ci)
    gate_valves(parts, ci, mj())
    parts.append({"name": 'Valve box, 5-1/4" shaft', "category": "Valve", "ifc": "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.VALVECHAMBER", "description": "Two-piece screw-type cast iron valve box, 5-1/4 in shaft (Tyler Union 6850 series); the shaft stretches to the valve.", "stack": valve_box_stack()})
    for r in fit(PFIT, "curb stop") + fit(PFIT, "corporation stop"):
        n, L = float(r["nominal_in"]), dim(r, "overall_length")
        if not L: continue
        kind = "curb stop" if "curb" in r["kind"] else "corporation stop"
        od = n * 1.25
        parts.append({"name": '%s %s' % (size(n), kind), "category": "Valve", "ifc": "IFCVALVETYPE.STOPCOCK", "mount": "pipe", "description": src(r) + " Body drawn in proportion.",
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))],
                      "solids": [cyl((-L / 2, 0, n / 2), (L / 2, 0, n / 2), od / 2, 0, "Brass"), cyl((0, 0, n / 2), (0, 0, n / 2 + od * 1.3), od * 0.45, 0, "Brass")]})
    for r in fit(PFIT, "service saddle"):
        n, od = float(r["nominal_in"]), dim(r, "pipe_od")
        if not od: continue
        parts.append({"name": '%s service saddle, double strap' % size(n), "category": "Fitting", "ifc": "IFCPIPEFITTINGTYPE.ENTRY", "mount": "pipe", "description": src(r) + " Drawn in proportion on the pipe's outside diameter.",
                      "ports": [port("Tap", "out", 90, '1"')], "solids": ring(od, 0.5, 4.0, od / 2 - 0.4, DI) + [cyl((0, 0, od / 2 - 0.4), (0, 0, od + 1.2), 1.25, 0, DI)]})
    for r in fit(PFIT, "meter box"):
        L, W, D = dim(r, "nominal_length"), dim(r, "nominal_width"), dim(r, "depth")
        if L and W and D:
            parts.append({"name": "Meter box %gx%gx%g" % (W, L, D), "category": "Meter", "ifc": "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.METERCHAMBER", "description": src(r) + " Nominal size; walls drawn 1 in thick.",
                          "stack": [{"name": "Lid %gx%g" % (W, L), "shape": "slab", "length": L, "width": W, "height": 2, "material": "Polymer concrete"},
                                    {"name": "Box %gx%gx%g" % (W, L, D), "shape": "box", "length": L, "width": W, "height": D, "wall": 1, "material": "Polymer concrete"}]})
    for r in fit(PFIT, "air"):
        n, H, W, L = float(r["nominal_in"]), dim(r, "overall_height"), dim(r, "width"), dim(r, "overall_length")
        if H and W:
            parts.append({"name": '%s combination air valve' % size(n), "category": "Valve", "ifc": "IFCVALVETYPE.AIRRELEASE", "mount": "pipe", "description": src(r) + " Body drawn as a cylinder of the listed height and width.",
                          "ports": [port("Inlet", "in", 270, size(n))], "solids": [cyl((0, 0, 6), (0, 0, 6 + H), W / 2, 0, DI), cyl((0, 0, 0), (0, 0, 6), n / 2 + 0.3, 0, DI)]})
    lib["parts"] = unique(parts)
    return lib


def hydrant(name, desc, pumper_h, top_h, flange_h=3.0, barrel=8.0, shoe=6.9):
    """A dry-barrel hydrant on its 6 in lateral: the shoe on the pipe, the lower barrel stretching to grade, and
    the upper barrel, bonnet and nozzles above it."""
    zc = shoe / 2 - 0.4
    red = "Ductile iron (hydrant red)"
    on_pipe = bend(90, shoe, 9.0, zc, 0.4, DI, shoe + 4.5, 2.5)          # the shoe: MJ inlet, turning up
    # Turned so its outlet points up: built in plan, then stood on end.
    shoe_solids = [elbow((-4.5, 0, zc + 4.5), (-4.5, 0, zc), [0, -1, 0], 90, shoe / 2, 0.4, DI),
                   cyl((-11, 0, zc), (-4.5, 0, zc), shoe / 2, 0.4, DI), cyl((-11, 0, zc), (-8.5, 0, zc), (shoe + 4.5) / 2, 2.6, DI),
                   cyl((0, 0, zc + 4.5), (0, 0, zc + 9), barrel / 2 + 1.2, 0, DI)]
    above = [cyl((0, 0, 0), (0, 0, flange_h), barrel / 2 + 1.5, 0, red), cyl((0, 0, flange_h), (0, 0, top_h - 7), barrel / 2, 0, red),
             cone((0, 0, top_h - 7), (0, 0, top_h - 1.5), barrel / 2 + 0.6, 2.2, 0, red), box((-0.9, -0.9, top_h - 1.5), (0.9, 0.9, top_h), 0, red),
             cyl((0, 0, pumper_h), (barrel / 2 + 3.5, 0, pumper_h), 3.1, 0, red), cyl((barrel / 2 + 3.5, 0, pumper_h), (barrel / 2 + 5.5, 0, pumper_h), 3.6, 0, red),
             cyl((0, -barrel / 2 - 3, pumper_h), (0, barrel / 2 + 3, pumper_h), 2.0, 0, red),
             cyl((0, -barrel / 2 - 4.5, pumper_h), (0, -barrel / 2 - 3, pumper_h), 2.4, 0, red), cyl((0, barrel / 2 + 3, pumper_h), (0, barrel / 2 + 4.5, pumper_h), 2.4, 0, red)]
    return {"name": name, "category": "Hydrant", "ifc": "IFCFIRESUPPRESSIONTERMINALTYPE.FIREHYDRANT", "mount": "pipe", "sump": -(zc + 9), "description": desc,
            "ports": [port("Inlet", "in", 180, '6"')], "solids": shoe_solids + at_rim(above),
            "stack": [{"name": "Lower barrel", "shape": "cylinder", "length": barrel, "height": 42, "wall": 0.5, "material": DI, "stretches": True}]}


def backflow(name, ifc, desc, n, od, L, H):
    """A detector or backflow assembly above grade on two risers, drawn for 36 in of cover: body between two
    shut-off valves with their stems `H` above the centre line, and a bypass meter on the side."""
    zc, cover = 30.0, 36.0
    r = od / 2
    body = L * 0.42
    half = L / 2
    out = [cyl((-half, 0, zc), (half, 0, zc), r, 0, DI), cyl((-body / 2, 0, zc), (body / 2, 0, zc), r * 1.55, 0, "Ductile iron (hydrant red)")]
    for x in (-half + L * 0.14, half - L * 0.14):
        out += [cyl((x - L * 0.07, 0, zc), (x + L * 0.07, 0, zc), r * 1.4, 0, DI), cyl((x, 0, zc), (x, 0, zc + H * 0.85), max(r * 0.35, 0.8), 0, DI),
                cyl((x, 0, zc + H * 0.85), (x, 0, zc + H * 0.85 + 1), r * 1.3 + 2, 0, DI)]
    out += [cyl((-body / 2, r * 1.55 + 2, zc), (body / 2, r * 1.55 + 2, zc), 0.6, 0, "Brass"), box((-3, r * 1.55, zc - 2.5), (3, r * 1.55 + 4, zc + 2.5), 0, "Brass")]
    for sgn in (-1, 1):
        x = sgn * half
        rb = max(od * 1.2, 6)
        out += [elbow((x, 0, zc - rb), (x, 0, zc), [0, sgn, 0], 90, r, 0, DI), cyl((x + sgn * rb, 0, zc - rb), (x + sgn * rb, 0, -cover + rb), r, 0, DI),
                elbow((x + sgn * 2 * rb, 0, -cover + rb), (x + sgn * rb, 0, -cover + rb), [0, sgn, 0], -90, r, 0, DI)]
    reach = half + 2 * max(od * 1.2, 6)
    return {"name": name, "category": "Backflow Preventer", "ifc": ifc, "description": desc,
            "ports": [port("Inlet", "in", 180, size(n), depth=cover + r), port("Outlet", "out", 0, size(n), depth=cover + r)], "solids": out, "_reach": reach}


def fire():
    lib = {"name": "Fire water", "unit": "inch",
           "description": "Underground fire service: C900 DR 14 and DR 18 and ductile iron CL350 fire main, dry- and wet-barrel hydrants, hydrant tees and ells, double check and reduced pressure detector assemblies (DCDA, RPDA) and backflow assemblies (DCVA, RPZ), post indicator valves with their posts, OS&Y gate valves, check valves and a fire department connection. Listed dimensions are from manufacturers' sheets; bodies are drawn in proportion around them."}
    pipes = []
    for dr in ("DR 14", "DR 18"):
        pipes += family_pipes(PRESSURE, "AWWA C900 PVC (CIOD)", "C900 %s fire main" % dr.replace(" ", ""), "Fire", "PVC C900 " + dr.replace(" ", ""), schedule=dr, key="C900 fire")
    pipes += family_pipes(PRESSURE, "Ductile iron pipe", "DIP CL350 fire main", "Fire", "Ductile iron CL350", schedule="350", n=0.012, note="cement-mortar lined", key="DI fire")
    lib["pipes"] = pipes
    ci = {n: v for (k, n), v in OD.items() if k in ("DI", "DI250", "C900", "DI fire", "C900 fire")}
    parts = []
    done = set()
    for r in fit(PFIT, "fire hydrant"):
        if "dry barrel" not in r["kind"].lower(): continue
        maker = re.sub(r"\s*fire hydrant.*", "", r["family"])
        mvo = dim(r, "main_valve_opening")
        pumper = dim(r, "ground_line_to_pumper_nozzle_centerline")
        top = dim(r, "ground_line_to_top_of_operating_nut", "ground_line_to_top")
        if not pumper or not top: continue
        name = "%s dry barrel hydrant, %s valve" % (maker, size(mvo or 5.25))
        if name in done: continue
        done.add(name)
        parts.append(hydrant(name, src(r) + " Two 2-1/2 in hose nozzles and a 4-1/2 in pumper nozzle %g in above the ground line, %g in to the top; 6 in MJ shoe. The barrel is drawn 8 in across (not listed) and stretches to the lateral." % (pumper, top),
                             pumper, top, dim(r, "ground_line_to_breaking_flange", default=3.0)))
    for r in fit(PFIT, "wet barrel"):
        H, flange, outlet = dim(r, "overall_height"), dim(r, "base_flange_od"), dim(r, "dim_20_50_as_published_outlet_centerline_height")
        if not H or not flange: continue
        red = "Ductile iron (hydrant red)"
        zc = 6.9 / 2 - 0.4
        oh = outlet or H * 0.7
        parts.append({"name": re.sub(r"\s*wet barrel.*", "", r["family"]) + " wet barrel hydrant", "category": "Hydrant", "ifc": "IFCFIRESUPPRESSIONTERMINALTYPE.FIREHYDRANT", "mount": "pipe", "sump": -(zc + 9),
                      "description": src(r) + " %g in high on an %g in base flange; the bury below it stretches to the lateral." % (H, flange), "ports": [port("Inlet", "in", 180, '6"')],
                      "solids": [elbow((-4.5, 0, zc + 4.5), (-4.5, 0, zc), [0, -1, 0], 90, 3.45, 0.4, DI), cyl((-11, 0, zc), (-4.5, 0, zc), 3.45, 0.4, DI), cyl((0, 0, zc + 4.5), (0, 0, zc + 9), 4.6, 0, DI)]
                      + at_rim([cyl((0, 0, 0), (0, 0, 1.2), flange / 2, 0, red), cyl((0, 0, 1.2), (0, 0, H - 3), 3.6, 0, red), cone((0, 0, H - 3), (0, 0, H), 3.6, 1.5, 0, red),
                                cyl((0, 0, oh), (7.5, 0, oh), 3.0, 0, red), cyl((0, -6.5, oh - 4), (0, 6.5, oh - 4), 2.0, 0, red)]),
                      "stack": [{"name": "Bury", "shape": "cylinder", "length": 6.9, "height": 36, "wall": 0.4, "material": DI, "stretches": True}]})
    # Hydrant tees and ells come with the water main's fittings; they are here as well so the fire library stands alone.
    tees = []
    c153(tees, ci)
    parts += [p for p in tees if "hydrant" in p["name"]]
    gate_valves(parts, ci, mj())
    parts = [p for p in parts if "gate valve" not in p["name"] or "MJ" in p["name"]]
    for r in fit(PFIT, "OS&Y"):
        n = float(r["nominal_in"])
        od = ci.get(n, (n * 1.1, 0.4))[0]
        L, A, fl = dim(r, "laying_length"), dim(r, "A_as_published"), dim(r, "flange_od")
        if not L or not A: continue
        zc = od / 2 - 0.4
        parts.append({"name": '%s OS&Y gate valve, flanged' % size(n), "category": "Valve", "ifc": "IFCVALVETYPE.ISOLATING", "mount": "pipe",
                      "description": src(r) + " Laying length %g in; %g in listed from the centre line to the top with the stem out. Body drawn in proportion." % (L, A),
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))],
                      "solids": gate_valve(od, L, A, zc, DI, fl or od + 4.5, 1.2, True) + [cyl((0, 0, zc + A - 3), (0, 0, zc + A - 2), max(od * 0.9, 5), 0, DI)]})
    posts = {float(r["nominal_in"]): r for r in fit(PFIT, "Kennedy 2945A")}
    for r in fit(PFIT, "Mueller P-2361"):
        n = float(r["nominal_in"])
        od = ci.get(n, (n * 1.1, 0.4))[0]
        L, A, fl = dim(r, "laying_length"), dim(r, "A_as_published"), dim(r, "flange_od")
        if not L or not A: continue
        zc = od / 2 - 0.4
        post = posts.get(n) or (list(posts.values()) or [None])[0]
        top = dim(post, "height_above_ground_line_to_top", default=46.25) if post else 46.25
        pd = dim(post, "top_section_diameter", default=6.0) if post else 6.0
        window = dim(post, "dim_36_3_4_as_published_above_ground", default=36.75) if post else 36.75
        head = [cyl((0, 0, 0), (0, 0, top - 6), pd / 2, 0, "Ductile iron (hydrant red)"), box((-pd / 2 - 0.5, -pd / 2 - 0.5, window - 4), (pd / 2 + 0.5, pd / 2 + 0.5, window + 4), 0, "Ductile iron (hydrant red)"),
                cone((0, 0, top - 6), (0, 0, top - 1.5), pd / 2 + 0.5, 1.6, 0, "Ductile iron (hydrant red)"), box((-0.9, -0.9, top - 1.5), (0.9, 0.9, top), 0, "Ductile iron (hydrant red)")]
        parts.append({"name": '%s post indicator valve with indicator post' % size(n), "category": "Indicator Post", "ifc": "IFCVALVETYPE.USERDEFINED:Post indicator valve", "mount": "pipe", "sump": -(zc + A - 2),
                      "description": src(r) + " Valve laying length %g in, flanged. Upright adjustable indicator post (%s): %g in above the ground line to the top, target window at %g in; its barrel stretches to the valve." % (L, re.sub(r"\s*\(.*", "", post["family"]) if post else "UL/FM", top, window),
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))],
                      "solids": gate_valve(od, L, A, zc, DI, fl or od + 4.5, 1.2, True)[:-1] + at_rim(head),
                      "stack": [{"name": "Post barrel", "shape": "cylinder", "length": pd, "height": 42, "wall": 0.4, "material": DI, "stretches": True}]})
    done = set()
    kinds = (("DCDA", "Double check detector assembly", "IFCVALVETYPE.DOUBLECHECK"), ("RPDA", "Reduced pressure detector assembly", "IFCVALVETYPE.USERDEFINED:Reduced pressure detector assembly"),
             ("DCVA", "Double check valve assembly", "IFCVALVETYPE.DOUBLECHECK"), ("RPZ", "Reduced pressure principle assembly", "IFCVALVETYPE.USERDEFINED:Reduced pressure zone assembly"))
    for r in PFIT:
        k = r["kind"]
        match = next((x for x in kinds if k.startswith(x[0])), None)
        if not match or "butterfly" in k.lower(): continue
        n = float(r["nominal_in"])
        L = dim(r, "laying_length")
        H = dim(r, "C_height_shutoff_open", "C_height_osy_open", default=None)
        maker = re.sub(r"\s+(double check|reduced pressure).*", "", r["family"])
        name = '%s %s (%s), %s' % (size(n), match[1].lower(), match[0], maker)
        if not L or name in done: continue
        done.add(name)
        od = ci.get(n, ({2.5: 2.875, 3.0: 3.5}.get(n, n * 1.1), 0.3))[0]
        p = backflow(name, match[2], src(r) + " %g in long with its OS&Y shut-offs%s%s. Drawn above grade on two risers for 36 in of cover; the body is in proportion." % (L, (", %g in from the centre line to the top of an open stem" % H) if H else "", (", %g lb" % r["weight_lb"]) if r.get("weight_lb") else ""),
                     n, od, L, H or max(od * 3, 12))
        p.pop("_reach")
        parts.append(p)
    for r in fit(PFIT, "swing check"):
        n, L = float(r["nominal_in"]), dim(r, "laying_length")
        if not L: continue
        od = ci.get(n, (n * 1.1, 0.4))[0]
        zc = od / 2 - 0.4
        parts.append({"name": '%s swing check valve, flanged' % size(n), "category": "Valve", "ifc": "IFCVALVETYPE.CHECK", "mount": "pipe", "description": src(r) + " Laying length %g in; body drawn in proportion." % L,
                      "ports": [port("A", "in", 180, size(n)), port("B", "out", 0, size(n))],
                      "solids": [cyl((-L / 2, 0, zc), (L / 2, 0, zc), od / 2, 0, DI), cyl((-L * 0.3, 0, zc + od * 0.15), (L * 0.3, 0, zc + od * 0.15), od * 0.72, 0, DI)] + hubs([(-L / 2, 0, 1, 0), (L / 2, 0, -1, 0)], od, zc, od + 4.5, 1.2, 0, DI)})
    for r in fit(PFIT, "fire dep"):
        H = dim(r, "overall_height", default=24)
        n = float(r["nominal_in"])
        brass = "Brass"
        parts.append({"name": '%s freestanding fire department connection, two 2-1/2" inlets' % size(n), "category": "Fire Department Connection", "ifc": "IFCFIRESUPPRESSIONTERMINALTYPE.BREECHINGINLET",
                      "description": src(r) + " %g in above grade; body and inlets drawn in proportion, riser for 36 in of cover." % H, "ports": [port("Outlet", "out", 180, size(n), depth=36 + n / 2)],
                      "solids": [cyl((0, 0, -36), (0, 0, H - 4), n / 2 + 0.25, 0, DI), cyl((0, 0, H - 6), (0, 0, H), n / 2 + 1.2, 0, brass),
                                 cyl((0, 0, H - 3), (5.5, 3.5, H - 1), 1.9, 0, brass), cyl((0, 0, H - 3), (5.5, -3.5, H - 1), 1.9, 0, brass),
                                 elbow((-max(n * 1.2, 6), 0, -36), (0, 0, -36), [0, 1, 0], 90, n / 2 + 0.25, 0, DI)]})
    for r in fit(PFIT, "Precast vault for detector"):
        il, iw, ih = dim(r, "interior_length"), dim(r, "interior_width"), dim(r, "interior_height")
        if il and iw and ih:
            w = 6
            parts.append({"name": "Detector check vault %g x %g x %g ft inside" % (iw / 12, il / 12, ih / 12), "category": "Vault", "ifc": "IFCDISTRIBUTIONCHAMBERELEMENTTYPE.VALVECHAMBER",
                          "description": src(r) + " Walls drawn 6 in thick (not listed).",
                          "stack": [{"name": "Access hatch", "shape": "frame", "length": 36, "height": 4, "material": "Steel"}, {"name": "Top", "shape": "slab", "length": il + 2 * w, "width": iw + 2 * w, "height": 8},
                                    {"name": "Vault", "shape": "box", "length": il + 2 * w, "width": iw + 2 * w, "height": ih, "wall": w}, {"name": "Floor", "shape": "slab", "length": il + 2 * w, "width": iw + 2 * w, "height": w}]})
    lib["parts"] = unique(parts)
    return lib


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    write("drainage-structures", drainage_structures())
    write("wastewater-structures", wastewater_structures())
    write("pvc-schedule-40", pvc_schedule(40))
    write("pvc-schedule-80", pvc_schedule(80))
    write("c900-water-main", water())
    write("fire-water", fire())
    write("pe-gas", gas())
    write("electrical-conduit", conduit())

import Foundation

/// Writes LandXML 1.2 in the layout Civil 3D's exporter produces so the result
/// round-trips into Civil 3D (Insert > LandXML).
public enum LandXMLWriter {
    public static func write(project: Project, extraSurfaces: [TinSurface] = []) -> Data {
        var x = ""
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func f(_ v: Double) -> String { String(format: "%.6f", v) }
        let now = Date()
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"
        x += "<?xml version=\"1.0\"?>\n"
        x += "<LandXML xmlns=\"http://www.landxml.org/schema/LandXML-1.2\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xsi:schemaLocation=\"http://www.landxml.org/schema/LandXML-1.2 http://www.landxml.org/schema/LandXML-1.2/LandXML-1.2.xsd\" date=\"\(df.string(from: now))\" time=\"\(tf.string(from: now))\" version=\"1.2\" language=\"English\" readOnly=\"false\">\n"
        x += "  <Units>\n"
        if project.linearUnit.isMetric {
            x += "    <Metric areaUnit=\"squareMeter\" linearUnit=\"meter\" volumeUnit=\"cubicMeter\" temperatureUnit=\"celsius\" pressureUnit=\"milliBars\" diameterUnit=\"millimeter\" angularUnit=\"decimal degrees\" directionUnit=\"decimal degrees\"></Metric>\n"
        } else {
            x += "    <Imperial areaUnit=\"squareFoot\" linearUnit=\"\(project.linearUnit.landXMLName)\" volumeUnit=\"cubicYard\" temperatureUnit=\"fahrenheit\" pressureUnit=\"inchHG\" diameterUnit=\"inch\" angularUnit=\"decimal degrees\" directionUnit=\"decimal degrees\"></Imperial>\n"
        }
        x += "  </Units>\n"
        x += "  <Project name=\"\(esc(project.name))\"></Project>\n"
        x += "  <Application name=\"Civil Studio Desktop\" desc=\"Civil Studio Desktop\" manufacturer=\"Civil Studio\" version=\"1.0\" manufacturerURL=\"\" timeStamp=\"\(df.string(from: now))T\(tf.string(from: now))\"></Application>\n"
        if !project.points.isEmpty {
            x += "  <CgPoints>\n"
            for p in project.points {
                x += "    <CgPoint name=\"\(p.number)\"\(p.rawDescription.isEmpty ? "" : " desc=\"\(esc(p.rawDescription))\"")>\(f(p.northing)) \(f(p.easting)) \(f(p.elevation))</CgPoint>\n"
            }
            x += "  </CgPoints>\n"
        }
        let surfaces = project.surfaces + extraSurfaces
        if !surfaces.isEmpty {
            x += "  <Surfaces>\n"
            for s in surfaces {
                x += "    <Surface name=\"\(esc(s.name))\" desc=\"\(esc(s.description))\">\n"
                x += "      <Definition surfType=\"TIN\">\n        <Pnts>\n"
                for (i, v) in s.vertices.enumerated() {
                    x += "          <P id=\"\(i + 1)\">\(f(v.northing)) \(f(v.easting)) \(f(v.elevation))</P>\n"
                }
                x += "        </Pnts>\n        <Faces>\n"
                for t in s.triangles { x += "          <F>\(t.a + 1) \(t.b + 1) \(t.c + 1)</F>\n" }
                x += "        </Faces>\n      </Definition>\n    </Surface>\n"
            }
            x += "  </Surfaces>\n"
        }
        if !project.alignments.isEmpty {
            x += "  <Alignments>\n"
            for a in project.alignments {
                let g = AlignmentGeometry(alignment: a)
                x += "    <Alignment name=\"\(esc(a.name))\" length=\"\(f(g.length))\" staStart=\"\(f(a.startingStation))\" desc=\"\(esc(a.description))\">\n"
                x += "      <CoordGeom>\n"
                for e in g.entities {
                    switch e {
                    case .line(let s, let en):
                        x += "        <Line length=\"\(f(e.length))\">\n          <Start>\(f(s.northing)) \(f(s.easting))</Start>\n          <End>\(f(en.northing)) \(f(en.easting))</End>\n        </Line>\n"
                    case .arc(let s, let en, let c, let r, let cw, let pi):
                        let chord = s.distance(to: en)
                        x += "        <Curve rot=\"\(cw ? "cw" : "ccw")\" chord=\"\(f(chord))\" length=\"\(f(e.length))\" radius=\"\(f(r))\" delta=\"\(f(abs(e.sweepAngle) * 180 / .pi))\">\n"
                        x += "          <Start>\(f(s.northing)) \(f(s.easting))</Start>\n          <Center>\(f(c.northing)) \(f(c.easting))</Center>\n          <End>\(f(en.northing)) \(f(en.easting))</End>\n          <PI>\(f(pi.northing)) \(f(pi.easting))</PI>\n        </Curve>\n"
                    }
                }
                x += "      </CoordGeom>\n"
                for p in a.profiles {
                    x += "      <Profile name=\"\(esc(p.name))\">\n"
                    switch p.kind {
                    case .surface:
                        x += "        <ProfSurf name=\"\(esc(p.name))\">\n          <PntList2D>\(p.samples.map { "\(f($0.station)) \(f($0.elevation))" }.joined(separator: " "))</PntList2D>\n        </ProfSurf>\n"
                    case .layout:
                        x += "        <ProfAlign name=\"\(esc(p.name))\">\n"
                        for pvi in p.pvis.sorted(by: { $0.station < $1.station }) {
                            if pvi.curveLength > 0 {
                                x += "          <ParaCurve length=\"\(f(pvi.curveLength))\">\(f(pvi.station)) \(f(pvi.elevation))</ParaCurve>\n"
                            } else {
                                x += "          <PVI>\(f(pvi.station)) \(f(pvi.elevation))</PVI>\n"
                            }
                        }
                        x += "        </ProfAlign>\n"
                    }
                    x += "      </Profile>\n"
                }
                x += "    </Alignment>\n"
            }
            x += "  </Alignments>\n"
        }
        let parcels = project.sites.flatMap(\.parcels)
        if !parcels.isEmpty {
            x += "  <Parcels>\n"
            for p in parcels {
                x += "    <Parcel name=\"\(esc(p.name))\" area=\"\(f(p.area))\" class=\"\(esc(p.style))\" parcelNumber=\"\(p.number)\"\(p.description.isEmpty ? "" : " desc=\"\(esc(p.description))\"")>\n      <CoordGeom>\n"
                for seg in p.segments {
                    x += "        <Line length=\"\(f(seg.length))\">\n          <Start>\(f(seg.start.northing)) \(f(seg.start.easting))</Start>\n          <End>\(f(seg.end.northing)) \(f(seg.end.easting))</End>\n        </Line>\n"
                }
                x += "      </CoordGeom>\n    </Parcel>\n"
            }
            x += "  </Parcels>\n"
        }
        let featureLines = project.sites.flatMap(\.featureLines)
        if !featureLines.isEmpty {
            x += "  <PlanFeatures>\n"
            for fl in featureLines {
                x += "    <PlanFeature name=\"\(esc(fl.name))\">\n      <CoordGeom>\n"
                let n = fl.closed ? fl.points.count : fl.points.count - 1
                for i in 0..<max(n, 0) {
                    let a = fl.points[i], b = fl.points[(i + 1) % fl.points.count]
                    x += "        <Line>\n          <Start>\(f(a.northing)) \(f(a.easting)) \(f(a.elevation))</Start>\n          <End>\(f(b.northing)) \(f(b.easting)) \(f(b.elevation))</End>\n        </Line>\n"
                }
                x += "      </CoordGeom>\n    </PlanFeature>\n"
            }
            x += "  </PlanFeatures>\n"
        }
        if !project.pipeNetworks.isEmpty {
            x += "  <PipeNetworks>\n"
            for n in project.pipeNetworks {
                // LandXML pipes join structures, so each run vertex becomes a
                // Struct: the placed structure there, or a null "node" at a bend.
                struct Node { var name: String; var location: Point2D; var rim: Double; var sump: Double; var structure: NetworkStructure?; var inverts: [(elev: Double, dir: String, pipe: String)] = [] }
                var nodes: [Node] = []
                func nodeIndex(at p: Point2D, invert: Double) -> Int {
                    if let i = nodes.firstIndex(where: { $0.location.distance(to: p) <= PipeNetwork.connectionTolerance }) { return i }
                    if let s = n.structure(at: p) {
                        nodes.append(Node(name: s.name, location: s.location, rim: s.rimElevation, sump: n.sumpElevation(of: s, catalog: project.structureCatalog), structure: s))
                    } else {
                        nodes.append(Node(name: "Node - (\(nodes.count + 1))", location: p, rim: invert + 1, sump: invert, structure: nil))
                    }
                    return nodes.count - 1
                }
                struct Seg { var name: String; var a: Int; var b: Int; var type: PipeType?; var length: Double; var slope: Double }
                var segs: [Seg] = []
                for r in n.runs where r.points.count >= 2 {
                    let t = project.pipeCatalog.type(id: r.pipeTypeID)
                    let slopes = r.slopes()
                    for i in 1..<r.points.count {
                        let a = nodeIndex(at: r.points[i - 1].plan, invert: r.points[i - 1].z)
                        let b = nodeIndex(at: r.points[i].plan, invert: r.points[i].z)
                        let name = r.points.count == 2 ? r.name : "\(r.name)-\(i)"
                        nodes[a].inverts.append((r.points[i - 1].z, "out", name))
                        nodes[b].inverts.append((r.points[i].z, "in", name))
                        segs.append(Seg(name: name, a: a, b: b, type: t, length: r.points[i - 1].plan.distance(to: r.points[i].plan), slope: slopes[i - 1]))
                    }
                }
                for s in n.structures where !nodes.contains(where: { $0.structure?.id == s.id }) {
                    nodes.append(Node(name: s.name, location: s.location, rim: s.rimElevation, sump: n.sumpElevation(of: s, catalog: project.structureCatalog), structure: s))
                }
                x += "    <PipeNetwork name=\"\(esc(n.name))\" pipeNetType=\"storm\"\(n.description.isEmpty ? "" : " desc=\"\(esc(n.description))\"")>\n      <Structs>\n"
                for nd in nodes {
                    x += "        <Struct name=\"\(esc(nd.name))\" elevRim=\"\(f(nd.rim))\" elevSump=\"\(f(nd.sump))\">\n          <Center>\(f(nd.location.northing)) \(f(nd.location.easting))</Center>\n"
                    if let s = nd.structure, let t = project.structureCatalog.type(id: s.structureTypeID), t.category != .null {
                        let fp = project.structureCatalog.footprint(of: t)
                        if fp.round { x += "          <CircStruct diameter=\"\(f(fp.length))\"></CircStruct>\n" }
                        else { x += "          <RectStruct length=\"\(f(fp.length))\" width=\"\(f(fp.width))\"></RectStruct>\n" }
                    }
                    for inv in nd.inverts { x += "          <Invert elev=\"\(f(inv.elev))\" flowDir=\"\(inv.dir)\" refPipe=\"\(esc(inv.pipe))\"></Invert>\n" }
                    x += "        </Struct>\n"
                }
                x += "      </Structs>\n      <Pipes>\n"
                for sg in segs {
                    x += "        <Pipe name=\"\(esc(sg.name))\" refStart=\"\(esc(nodes[sg.a].name))\" refEnd=\"\(esc(nodes[sg.b].name))\" length=\"\(f(sg.length))\" slope=\"\(f(sg.slope))\">\n"
                    let d = sg.type?.innerDiameter ?? 0.3, th = sg.type?.wallThickness ?? 0.03, mat = sg.type?.material ?? "Concrete"
                    switch sg.type?.shape ?? .circular {
                    case .circular: x += "          <CircPipe diameter=\"\(f(d))\" thickness=\"\(f(th))\" material=\"\(esc(mat))\"></CircPipe>\n"
                    case .rectangular: x += "          <RectPipe width=\"\(f(d))\" height=\"\(f(sg.type!.innerHeight))\" thickness=\"\(f(th))\" material=\"\(esc(mat))\"></RectPipe>\n"
                    case .elliptical: x += "          <ElliPipe span=\"\(f(d))\" rise=\"\(f(sg.type!.innerHeight))\" thickness=\"\(f(th))\" material=\"\(esc(mat))\"></ElliPipe>\n"
                    }
                    x += "        </Pipe>\n"
                }
                x += "      </Pipes>\n    </PipeNetwork>\n"
            }
            x += "  </PipeNetworks>\n"
        }
        x += "</LandXML>\n"
        return Data(x.utf8)
    }
}

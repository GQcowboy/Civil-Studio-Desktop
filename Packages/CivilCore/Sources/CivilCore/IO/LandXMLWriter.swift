import Foundation

/// Writes LandXML 1.2 in the layout Civil 3D's exporter produces so the result
/// round-trips into Civil 3D (Insert > LandXML).
public enum LandXMLWriter {
    public static func write(project: Project) -> Data {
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
        if !project.surfaces.isEmpty {
            x += "  <Surfaces>\n"
            for s in project.surfaces {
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
        x += "</LandXML>\n"
        return Data(x.utf8)
    }
}

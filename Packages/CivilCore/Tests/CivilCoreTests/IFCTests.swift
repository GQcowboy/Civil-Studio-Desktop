import XCTest
@testable import CivilCore

final class IFCTests: XCTestCase {
    func testGUIDIs22Characters() {
        let g = IFC.guid(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!)
        XCTAssertEqual(g.count, 22)
        XCTAssertEqual(IFC.guid(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!), g)
        XCTAssertNotEqual(IFC.guid(), IFC.guid())
    }

    func testRoundTripInFeet() throws {
        var p = Project(name: "RT", linearUnit: .foot)
        let storm = p.pipeCatalog.types.first { $0.nominalSize == "18\"" && $0.service == "Storm" }!
        var n = PipeNetwork(name: "Storm")
        n.runs.append(PipeRun(name: "Pipe - (1)", pipeTypeID: storm.id, points: [Point3D(x: 1000, y: 2000, z: 90), Point3D(x: 1100, y: 2000, z: 89.5), Point3D(x: 1100, y: 2080, z: 89)]))
        n.structures.append(NetworkStructure(name: "CB 1", structureTypeID: StructureCatalog.Stock.catchBasin, location: Point2D(x: 1000, y: 2000), rimElevation: 96))
        n.structures.append(NetworkStructure(name: "MH 1", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 1100, y: 2080), rimElevation: 95.5, rotation: 90))
        p.pipeNetworks.append(n)
        let text = IFCWriter.write(project: p)
        XCTAssertTrue(text.hasPrefix("ISO-10303-21;"))
        XCTAssertEqual(text.components(separatedBy: "IFCPIPESEGMENT(").count - 1, 2)
        XCTAssertEqual(text.components(separatedBy: "IFCDISTRIBUTIONCHAMBERELEMENT(").count - 1, 2)
        XCTAssertTrue(text.contains("IFCCIRCLEHOLLOWPROFILEDEF"))
        XCTAssertTrue(text.contains("IFCMAPCONVERSION"))
        let r = try IFCReader.read(text: text).scaled(to: .foot)
        XCTAssertEqual(r.pipeSegments, 2)
        XCTAssertEqual(r.structures, 2)
        // The two segments chain back into one 3-vertex run with the inverts intact.
        XCTAssertEqual(r.network.runs.count, 1)
        let run = r.network.runs[0]
        XCTAssertEqual(run.points.count, 3)
        XCTAssertEqual(run.points[0].x, 1000, accuracy: 1e-3)
        XCTAssertEqual(run.points[2].y, 2080, accuracy: 1e-3)
        XCTAssertEqual(run.points[0].z, 90, accuracy: 1e-3)
        XCTAssertEqual(run.points[2].z, 89, accuracy: 1e-3)
        XCTAssertEqual(run.name, "Pipe - (1)")
        let t = r.network.pendingPipeTypes.first { $0.id == run.pipeTypeID }!
        XCTAssertEqual(t.innerDiameter, storm.innerDiameter, accuracy: 1e-4)
        XCTAssertEqual(t.wallThickness, storm.wallThickness, accuracy: 1e-4)
        XCTAssertEqual(t.material, "RCP")
        let mh = r.network.structures.first { $0.name == "MH 1" }!
        XCTAssertEqual(mh.rimElevation, 95.5, accuracy: 1e-3)
        XCTAssertEqual(mh.sumpOverride ?? 0, n.sumpElevation(of: n.structures[1], catalog: p.structureCatalog), accuracy: 1e-3)
        XCTAssertEqual(mh.rotation, 90, accuracy: 1e-6)
        let st = r.network.pendingStructureTypes.first { $0.id == mh.structureTypeID }!
        XCTAssertEqual(st.category, .manhole)
        XCTAssertEqual(st.parts.count, 4)
        // Adopting the network into a project brings the catalog entries along.
        // Adopting the network into a project matches the imported size to the stock 18" RCP.
        var q = Project(name: "Q", linearUnit: .foot)
        q.add(network: r.network)
        XCTAssertEqual(q.pipeNetworks[0].runs[0].pipeTypeID, storm.id)
        XCTAssertNotNil(q.structureCatalog.type(id: mh.structureTypeID))
        XCTAssertEqual(q.structureCatalog.stack(st, rim: mh.rimElevation, sump: mh.sumpOverride!).count, 4)
    }

    func testExportPositionAndUnits() throws {
        var p = Project(name: "Geo", linearUnit: .usSurveyFoot)
        let storm = p.pipeCatalog.types.first { $0.nominalSize == "18\"" && $0.service == "Storm" }!
        var n = PipeNetwork(name: "Storm")
        n.runs.append(PipeRun(name: "Pipe - (1)", pipeTypeID: storm.id, points: [Point3D(x: 3_100_250, y: 1_700_500, z: 5280), Point3D(x: 3_100_400, y: 1_700_620, z: 5278)]))
        n.structures.append(NetworkStructure(name: "MH 1", structureTypeID: StructureCatalog.Stock.manhole, location: Point2D(x: 3_100_250, y: 1_700_500), rimElevation: 5288))
        p.pipeNetworks.append(n)
        XCTAssertEqual(IFCWriter.localOrigin(project: p), Point2D(x: 3_100_250, y: 1_700_500))

        func firstPlacementAfter(_ marker: String, in text: String) -> String { String(text[text.range(of: marker)!.lowerBound...].prefix(200)) }
        for position in IFCExportOptions.Position.allCases {
            for units in IFCExportOptions.Units.allCases {
                let text = IFCWriter.write(project: p, options: IFCExportOptions(position: position, units: units))
                // Whatever the choice, reading it back puts the network where it was.
                let r = try IFCReader.read(text: text).scaled(to: .usSurveyFoot)
                let run = try XCTUnwrap(r.network.runs.first)
                if position == .localOrigin {
                    XCTAssertEqual(run.points[0].x, 0, accuracy: 1e-2); XCTAssertEqual(run.points[1].y, 120, accuracy: 1e-2)
                    XCTAssertFalse(text.contains("IFCMAPCONVERSION"))
                } else {
                    XCTAssertEqual(run.points[0].x, 3_100_250, accuracy: 1e-2); XCTAssertEqual(run.points[1].y, 1_700_620, accuracy: 1e-2)
                    XCTAssertTrue(text.contains("IFCMAPCONVERSION"))
                }
                XCTAssertEqual(run.points[0].z, 5280, accuracy: 1e-2)
                XCTAssertEqual(text.contains("IFCCONVERSIONBASEDUNIT"), units == .drawing)
                if units == .drawing { XCTAssertTrue(text.contains("'US SURVEY FOOT'")) }
                // On the drawing's coordinates the site itself sits at the real easting and northing, in the file's unit.
                let site = text.contains("IFCCARTESIANPOINT((3100250.0,1700500.0,0.0))")
                XCTAssertEqual(site, position == .drawingCoordinates && units == .drawing, "\(position) \(units)")
                if position == .mapConversion, units == .drawing { XCTAssertTrue(text.contains(",3100250.0,1700500.0,0.0,1.0,0.0,1.0)")) }
                if position == .drawingCoordinates { XCTAssertTrue(text.contains(",0.0,0.0,0.0,1.0,0.0,1.0)")) }
            }
        }
        // A catalog coordinate system is named in the file.
        p.geoLocation = CoordinateSystemCatalog.all.first!.geoLocation(unit: .usSurveyFoot)
        XCTAssertTrue(IFCWriter.write(project: p).contains("IFCPROJECTEDCRS('\(CoordinateSystemCatalog.all.first!.code)'"))
    }

    func testSweptDiskPipeInMillimetres() throws {
        // A Revit-style water main: swept disk along a polyline, units in mm, with a map conversion.
        let ifc = """
        ISO-10303-21;
        HEADER;FILE_DESCRIPTION((''),'2;1');FILE_NAME('','',(''),(''),'','','');FILE_SCHEMA(('IFC4'));ENDSEC;
        DATA;
        #1=IFCSIUNIT(*,.LENGTHUNIT.,.MILLI.,.METRE.);
        #2=IFCUNITASSIGNMENT((#1));
        #3=IFCCARTESIANPOINT((0.,0.,0.));
        #4=IFCAXIS2PLACEMENT3D(#3,$,$);
        #5=IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.E-05,#4,$);
        #6=IFCPROJECT('0YvctVUKr0kugbFTf53O9L',$,'P',$,$,$,$,(#5),#2);
        #7=IFCPROJECTEDCRS('EPSG:0',$,$,$,$,$,$);
        #8=IFCMAPCONVERSION(#5,#7,500000.,100000.,0.,1.,0.,1.);
        #9=IFCLOCALPLACEMENT($,#4);
        #10=IFCCARTESIANPOINT((1000.,2000.,-1500.));
        #11=IFCAXIS2PLACEMENT3D(#10,$,$);
        #12=IFCLOCALPLACEMENT(#9,#11);
        #13=IFCCARTESIANPOINT((0.,0.,0.));
        #14=IFCCARTESIANPOINT((10000.,0.,0.));
        #15=IFCCARTESIANPOINT((10000.,5000.,-200.));
        #16=IFCPOLYLINE((#13,#14,#15));
        #17=IFCSWEPTDISKSOLID(#16,110.,100.,$,$);
        #18=IFCSHAPEREPRESENTATION(#5,'Body','AdvancedSweptSolid',(#17));
        #19=IFCPRODUCTDEFINITIONSHAPE($,$,(#18));
        #20=IFCPIPESEGMENT('1YvctVUKr0kugbFTf53O9L',$,'Fire main','',$,#12,#19,$,.RIGIDSEGMENT.);
        #21=IFCMATERIAL('Ductile iron');
        #22=IFCRELASSOCIATESMATERIAL('2YvctVUKr0kugbFTf53O9L',$,$,$,(#20),#21);
        ENDSEC;
        END-ISO-10303-21;
        """
        let r = try IFCReader.read(text: ifc)
        XCTAssertEqual(r.pipeSegments, 1)
        XCTAssertEqual(r.network.runs.count, 1)
        let run = r.network.runs[0]
        XCTAssertEqual(run.points.count, 3)
        // mm → m, placed at (1, 2, -1.5) m then shifted by the map conversion (500000 mm, 100000 mm);
        // invert = centreline − inner radius (0.1 m).
        XCTAssertEqual(run.points[0].x, 501, accuracy: 1e-6)
        XCTAssertEqual(run.points[0].y, 102, accuracy: 1e-6)
        XCTAssertEqual(run.points[0].z, -1.5 - 0.1, accuracy: 1e-6)
        XCTAssertEqual(run.points[2].x, 511, accuracy: 1e-6)
        XCTAssertEqual(run.points[2].z, -1.7 - 0.1, accuracy: 1e-6)
        let t = r.network.pendingPipeTypes[0]
        XCTAssertEqual(t.innerDiameter, 0.2, accuracy: 1e-9)
        XCTAssertEqual(t.wallThickness, 0.01, accuracy: 1e-9)
        XCTAssertEqual(t.material, "Ductile iron")
        XCTAssertEqual(t.service, "Fire")
        XCTAssertEqual(t.nominalSize, "200 mm")
        // Scaling to feet divides lengths by 0.3048.
        let ft = r.scaled(to: .foot)
        XCTAssertEqual(ft.network.pendingPipeTypes[0].innerDiameter, 0.2 / 0.3048, accuracy: 1e-9)
        XCTAssertEqual(ft.network.runs[0].points[0].x, 501 / 0.3048, accuracy: 1e-6)
    }
}

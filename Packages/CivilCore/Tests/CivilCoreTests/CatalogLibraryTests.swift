import XCTest
@testable import CivilCore

final class CatalogLibraryTests: XCTestCase {
    /// A small library in inches: two pipe sizes, a conduit, a 6" 90° bend on the pipe, a gate valve, a hydrant and a manhole.
    let source = """
    {"name": "Test Library", "description": "For the tests", "unit": "inch",
     "pipes": [
       {"name": "6\\" C900 DR18", "service": "Water", "material": "PVC C900 DR18", "nominal": "6\\"", "id": 6.09, "wall": 0.383, "n": 0.009, "color": 5, "notes": "AWWA C900, 235 psi"},
       {"name": "8\\" C900 DR18", "service": "Water", "material": "PVC C900 DR18", "nominal": "8\\"", "id": 7.98, "wall": 0.503},
       {"name": "4\\" PVC Sch 40 conduit", "service": "Electrical", "material": "PVC Sch 40 conduit", "nominal": "4\\"", "id": 3.998, "wall": 0.237}
     ],
     "parts": [
       {"name": "6\\" MJ 90° bend", "category": "Fitting", "ifc": "IFCPIPEFITTINGTYPE.BEND", "mount": "pipe", "description": "AWWA C153",
        "ports": [{"name": "A", "role": "in", "angle": 180, "size": "6\\""}, {"name": "B", "role": "out", "angle": 90, "size": "6\\""}],
        "solids": [{"kind": "elbow", "p": [-6, 6, 3.45], "q": [-6, 0, 3.45], "axis": [0, 0, 1], "angle": 90, "r": 3.45, "wall": 0.3, "material": "Ductile iron"},
                   {"kind": "cylinder", "p": [-8, 0, 3.45], "q": [-6, 0, 3.45], "r": 4.5, "wall": 1, "material": "Ductile iron"}]},
       {"name": "6\\" gate valve", "category": "Valve", "mount": "pipe",
        "solids": [{"kind": "cylinder", "p": [-5.25, 0, 3.45], "q": [5.25, 0, 3.45], "r": 4.5}, {"kind": "cone", "p": [0, 0, 3.45], "q": [0, 0, 20], "r": 4, "r2": 1.5}, {"kind": "box", "p": [-1, -1, 20], "q": [1, 1, 22]}]},
       {"name": "Hydrant, 4 ft bury", "category": "Hydrant", "sump": 0,
        "solids": [{"kind": "cylinder", "p": [0, 0, -48], "q": [0, 0, 24], "r": 4}, {"kind": "cylinder", "p": [0, -7, 18], "q": [0, 7, 18], "r": 2}]},
       {"name": "48\\" manhole", "category": "Manhole", "sump": 12,
        "ports": [{"name": "Out", "role": "out", "angle": 0, "depth": 72}],
        "stack": [{"name": "24\\" frame and cover", "shape": "frame", "length": 28, "height": 8, "material": "Cast iron"},
                  {"name": "48\\" cone", "shape": "cone", "length": 58, "top": 30, "height": 36, "wall": 5},
                  {"name": "48\\" riser", "shape": "cylinder", "length": 58, "height": 48, "wall": 5, "stretches": true},
                  {"name": "Base", "shape": "cylinder", "length": 64, "height": 8}]}
     ]}
    """

    func library() throws -> CatalogLibrary { try JSONDecoder().decode(CatalogSource.self, from: Data(source.utf8)).library() }

    func testSourceBecomesALibrary() throws {
        let lib = try library()
        XCTAssertEqual(lib.metersPerUnit, 0.0254)
        XCTAssertEqual(lib.pipes.map(\.nominalSize), ["6\"", "8\"", "4\""])
        XCTAssertEqual(lib.pipes[0].outerDiameter, 6.856, accuracy: 1e-9)
        XCTAssertEqual(lib.pipes[0].manningN, 0.009)
        XCTAssertEqual(lib.structures.types.map(\.category), [.fitting, .valve, .hydrant, .manhole])
        XCTAssertEqual(lib.structures.types[0].mount, .pipe)
        XCTAssertEqual(lib.structures.types[3].parts.count, 4)
        XCTAssertEqual(lib.structures.parts.count, 4)
        // Built again it is the same library, ids and all.
        XCTAssertEqual(try library(), lib)
        // Mistakes are named.
        XCTAssertThrowsError(try JSONDecoder().decode(CatalogSource.self, from: Data(#"{"name":"X","unit":"cubit"}"#.utf8)).library())
        XCTAssertThrowsError(try JSONDecoder().decode(CatalogSource.self, from: Data(#"{"name":"X","unit":"inch","parts":[{"name":"P","category":"Widget"}]}"#.utf8)).library())
        XCTAssertThrowsError(try JSONDecoder().decode(CatalogSource.self, from: Data(#"{"name":"X","unit":"inch","parts":[{"name":"P","category":"Valve"}]}"#.utf8)).library())
    }

    func testAnIFCLibraryReadsBackAsItWasWritten() throws {
        let lib = try library()
        let text = IFCCatalogWriter.write(lib)
        XCTAssertTrue(text.contains("FILE_SCHEMA(('IFC4'))"))
        for entity in ["IFCPIPESEGMENTTYPE(", "IFCCABLECARRIERSEGMENTTYPE(", "IFCPIPEFITTINGTYPE(", "IFCVALVETYPE(", "IFCFIRESUPPRESSIONTERMINALTYPE(", "IFCDISTRIBUTIONCHAMBERELEMENTTYPE(",
                       "IFCREVOLVEDAREASOLID(", "IFCEXTRUDEDAREASOLIDTAPERED(", "IFCREPRESENTATIONMAP(", "IFCMAPPEDITEM(", "IFCRELDEFINESBYTYPE(", "IFCPIPESEGMENT(", "IFCVALVE(", "'INCH'", "IFCMATERIAL('Ductile iron'"] {
            XCTAssertTrue(text.contains(entity), entity)
        }
        XCTAssertTrue(text.contains(".BEND.") && text.contains(".FIREHYDRANT.") && text.contains(".MANHOLE.") && text.contains(".CONDUITSEGMENT."))
        // Written twice it is the same file: nothing in it is random or dated.
        XCTAssertEqual(IFCCatalogWriter.write(lib), text)

        let back = try IFCCatalogReader.read(text: text)
        XCTAssertEqual(back.name, "Test Library"); XCTAssertEqual(back.description, "For the tests")
        XCTAssertEqual(back.metersPerUnit, 0.0254, accuracy: 1e-12)
        XCTAssertEqual(back.pipes, lib.pipes)
        XCTAssertEqual(back.structures.types.map(\.id), lib.structures.types.map(\.id))
        for (a, b) in zip(back.structures.types, lib.structures.types) {
            XCTAssertEqual(a.name, b.name); XCTAssertEqual(a.category, b.category); XCTAssertEqual(a.mount, b.mount)
            XCTAssertEqual(a.solids, b.solids); XCTAssertEqual(a.ports, b.ports); XCTAssertEqual(a.parts, b.parts)
            XCTAssertEqual(a.sumpDepth, b.sumpDepth); XCTAssertEqual(a.description, b.description)
        }
        XCTAssertEqual(back.structures.parts, lib.structures.parts)
        XCTAssertEqual(back.structures.types[0].ifcType, "IFCPIPEFITTINGTYPE.BEND")
        XCTAssertEqual(back.structures.types[0].name, "6\" MJ 90° bend")                          // the degree sign survives the STEP encoding
        XCTAssertTrue(text.contains("90\\X2\\00B0\\X0\\ bend"))
        XCTAssertEqual(back.structures.types[1].ifcType, "IFCVALVETYPE.ISOLATING")
        // Read and written again, the file is the same.
        XCTAssertEqual(IFCCatalogWriter.write(back), text)
    }

    func testGuidsGoBackToTheirIds() {
        for _ in 0..<20 { let u = UUID(); XCTAssertEqual(IFC.uuid(fromGuid: IFC.guid(u)), u) }
        XCTAssertNil(IFC.uuid(fromGuid: "short"))
    }

    func testAddingALibraryToADrawingInFeet() throws {
        let lib = try library()
        var p = Project(name: "T", linearUnit: .foot)
        let before = (p.pipeCatalog.types.count, p.structureCatalog.types.count)
        let added = p.addCatalog(lib)
        XCTAssertEqual(added.pipes, 3); XCTAssertEqual(added.parts, 4)
        XCTAssertEqual(p.pipeCatalog.types.count, before.0 + 3)
        let pipe = try XCTUnwrap(p.pipeCatalog.types.first { $0.name == "6\" C900 DR18" })
        XCTAssertEqual(pipe.innerDiameter, 6.09 / 12, accuracy: 1e-9)
        XCTAssertEqual(pipe.wallThickness, 0.383 / 12, accuracy: 1e-9)
        let bend = try XCTUnwrap(p.structureCatalog.types.first { $0.name == "6\" MJ 90° bend" })
        XCTAssertEqual(bend.solids[0].radius, 3.45 / 12, accuracy: 1e-9)
        let manhole = try XCTUnwrap(p.structureCatalog.types.first { $0.name == "48\" manhole" && $0.id == lib.structures.types[3].id })
        XCTAssertEqual(manhole.sumpDepth, 1, accuracy: 1e-9)
        XCTAssertEqual(manhole.ports[0].depthBelowRim, 6, accuracy: 1e-9)
        XCTAssertEqual(p.structureCatalog.part(id: manhole.parts[1].partID)?.length ?? 0, 58.0 / 12, accuracy: 1e-9)
        // Added again, nothing changes.
        let again = p.addCatalog(lib)
        XCTAssertEqual(again.pipes, 0); XCTAssertEqual(again.parts, 0)
        // It saves and opens with the drawing.
        let back = try ProjectCodec.decode(try ProjectCodec.encode(p))
        XCTAssertEqual(back.structureCatalog.type(id: bend.id), bend)
        XCTAssertEqual(back.pipeCatalog, p.pipeCatalog)
        // A drawing with no catalog parts is written as it always was.
        let plain = Project(name: "T", linearUnit: .foot)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain.structureCatalog), as: UTF8.self).contains("solids"))
    }

    func testWhereAPartSitsAndHowBigItIs() throws {
        var p = Project(name: "T", linearUnit: .foot)
        p.addCatalog(try library())
        let cat = p.structureCatalog
        let bend = try XCTUnwrap(cat.types.first { $0.name == "6\" MJ 90° bend" })
        let hydrant = try XCTUnwrap(cat.types.first { $0.name == "Hydrant, 4 ft bury" })
        // A fitting goes where the pipe goes: from the invert up to the top of its bell, well under the rim.
        let b = cat.extent(of: bend, rim: 100, sump: 95)
        XCTAssertEqual(b.bottom, 95 + (3.45 - 4.5) / 12, accuracy: 1e-6)
        XCTAssertEqual(b.top, 95 + (3.45 + 4.5) / 12, accuracy: 1e-6)
        // A hydrant stands on the rim: 2 ft above it and 4 ft below.
        let h = cat.extent(of: hydrant, rim: 100, sump: 96)
        XCTAssertEqual(h.top, 102, accuracy: 1e-6); XCTAssertEqual(h.bottom, 96, accuracy: 1e-6)
        // The elbow turns a quarter circle from pointing back along the run to pointing left.
        let path = bend.solids[0].elbowPath()
        XCTAssertEqual(path.first!.x, -0.5, accuracy: 1e-9); XCTAssertEqual(path.first!.y, 0, accuracy: 1e-9)
        XCTAssertEqual(path.last!.x, 0, accuracy: 1e-9); XCTAssertEqual(path.last!.y, 0.5, accuracy: 1e-9)
        // Footprints take the shape in: the hydrant is as wide as its nozzles.
        let fp = cat.footprint(of: hydrant)
        XCTAssertEqual(fp.width, 14.0 / 12, accuracy: 1e-6); XCTAssertFalse(fp.round)
        // A structure with only stacked parts is what it was.
        let manhole = try XCTUnwrap(cat.type(id: StructureCatalog.Stock.manhole))
        let m = cat.extent(of: manhole, rim: 100, sump: 92)
        XCTAssertEqual(m.top, 100, accuracy: 1e-9); XCTAssertEqual(m.bottom, 92, accuracy: 1e-9)
    }

    func testPartsTurnToMeetTheirPipes() throws {
        let lib = try library()
        let bend = lib.structures.types[0]              // ports: in at 180, out at 90 (a quarter turn to the left)
        // The run comes from the west and leaves to the north: as drawn.
        XCTAssertEqual(bend.rotation(fitting: [180, 90])!, 0, accuracy: 1e-9)
        // From the west, leaving to the south (a right turn): the same bend, turned a quarter the other way.
        XCTAssertEqual(bend.rotation(fitting: [180, 270])!, 90, accuracy: 1e-9)
        // From the south, leaving east.
        XCTAssertEqual(abs(bend.rotation(fitting: [270, 0])!), 180, accuracy: 1e-9)
        // A run that only turns 45 degrees cannot be met by a 90 bend: one end is on, the other as near as it gets.
        let near = bend.rotation(fitting: [180, 45])!
        XCTAssertTrue(abs(near) < 1e-9 || abs(near + 45) < 1e-9)
        // A part with one port faces away from its only pipe; with none, or no pipe, there is nothing to turn to.
        var hydrant = lib.structures.types[2]
        hydrant.ports = [StructurePort(name: "Inlet", role: .inlet, angle: 180, depthBelowRim: 4)]
        XCTAssertEqual(hydrant.rotation(fitting: [270])!, 90, accuracy: 1e-9)
        XCTAssertNil(lib.structures.types[1].rotation(fitting: [0, 180]))
        XCTAssertNil(bend.rotation(fitting: []))
    }

    func testADrawingsIFCCarriesThePartsAsWhatTheyAre() throws {
        var p = Project(name: "T", linearUnit: .foot)
        p.addCatalog(try library())
        let pipe = try XCTUnwrap(p.pipeCatalog.types.first { $0.name == "6\" C900 DR18" })
        let bend = try XCTUnwrap(p.structureCatalog.types.first { $0.name == "6\" MJ 90° bend" })
        let hydrant = try XCTUnwrap(p.structureCatalog.types.first { $0.name == "Hydrant, 4 ft bury" })
        var n = PipeNetwork(name: "Fire")
        n.runs = [PipeRun(name: "P-1", pipeTypeID: pipe.id, points: [Point3D(x: 0, y: 0, z: 96), Point3D(x: 20, y: 0, z: 96), Point3D(x: 20, y: 20, z: 96)])]
        n.structures = [NetworkStructure(name: "Bend", structureTypeID: bend.id, location: Point2D(x: 20, y: 0), rimElevation: 100),
                        NetworkStructure(name: "FH-1", structureTypeID: hydrant.id, location: Point2D(x: 20, y: 20), rimElevation: 100)]
        p.pipeNetworks = [n]
        let text = IFCWriter.write(project: p)
        XCTAssertTrue(text.contains("IFCPIPEFITTING(") && text.contains(".BEND."))
        XCTAssertTrue(text.contains("IFCREVOLVEDAREASOLID("))                     // the elbow itself, not a box
        XCTAssertTrue(text.contains("IFCFIRESUPPRESSIONTERMINAL(") && text.contains(".FIREHYDRANT."))
        XCTAssertFalse(text.contains("IFCDISTRIBUTIONCHAMBERELEMENT("))           // neither is a chamber
    }

    func testAPartTurnedInTheCatalogTakesUpItsTurnedSize() throws {
        // The stock headwall is 6 ft long and 1 ft thick, set square to the pipe that ends at it.
        let cat = StructureCatalog.stock(metric: false)
        let headwall = try XCTUnwrap(cat.type(id: StructureCatalog.Stock.headwall))
        XCTAssertEqual(headwall.parts[0].rotation, 90)
        let fp = cat.footprint(of: headwall)
        XCTAssertEqual(fp.length, 1, accuracy: 1e-9)          // along the pipe
        XCTAssertEqual(fp.width, 6, accuracy: 1e-9)           // across it
        // Turned back, it lies along the pipe again; at 45 degrees it takes up the diagonal both ways.
        var along = cat
        along.types[along.types.firstIndex { $0.id == headwall.id }!].parts[0].rotation = 0
        XCTAssertEqual(along.footprint(of: along.type(id: headwall.id)!).length, 6, accuracy: 1e-9)
        along.types[along.types.firstIndex { $0.id == headwall.id }!].parts[0].rotation = 45
        let skew = along.footprint(of: along.type(id: headwall.id)!)
        XCTAssertEqual(skew.length, 7 / 2.0.squareRoot(), accuracy: 1e-9); XCTAssertEqual(skew.width, skew.length, accuracy: 1e-9)
        // A round part does not care which way it is turned, and a part set off centre reaches that much farther.
        let manhole = try XCTUnwrap(cat.type(id: StructureCatalog.Stock.manhole))
        var off = cat
        let before = cat.footprint(of: manhole)
        off.types[off.types.firstIndex { $0.id == manhole.id }!].parts[0].rotation = 30
        XCTAssertEqual(off.footprint(of: off.type(id: manhole.id)!).length, before.length, accuracy: 1e-9)
        off.types[off.types.firstIndex { $0.id == manhole.id }!].parts[3].offsetX = 1          // its base, the widest part
        XCTAssertEqual(off.footprint(of: off.type(id: manhole.id)!).length, before.length + 2, accuracy: 1e-9)
    }

    func testALibraryFromElsewhere() throws {
        // Types with only the standard property sets: sizes come from them, shapes from the geometry's box.
        let text = """
        ISO-10303-21;
        HEADER;FILE_DESCRIPTION((''),'2;1');FILE_NAME('x.ifc','',(''),(''),'','','');FILE_SCHEMA(('IFC4'));ENDSEC;
        DATA;
        #1=IFCSIUNIT(*,.LENGTHUNIT.,.MILLI.,.METRE.);
        #2=IFCUNITASSIGNMENT((#1));
        #3=IFCPROJECT('0000000000000000000001',$,'Vendor parts',$,$,$,$,$,#2);
        #10=IFCPROPERTYSINGLEVALUE('InnerDiameter',$,IFCPOSITIVELENGTHMEASURE(150.),$);
        #11=IFCPROPERTYSINGLEVALUE('OuterDiameter',$,IFCPOSITIVELENGTHMEASURE(170.),$);
        #12=IFCPROPERTYSET('0000000000000000000002',$,'Pset_PipeSegmentTypeCommon',$,(#10,#11));
        #13=IFCPIPESEGMENTTYPE('0000000000000000000003',$,'DN150 water main',$,$,(#12),$,$,'DN150',.RIGIDSEGMENT.);
        #20=IFCCARTESIANPOINT((0.,0.,0.));
        #21=IFCAXIS2PLACEMENT3D(#20,$,$);
        #22=IFCRECTANGLEPROFILEDEF(.AREA.,$,$,400.,300.);
        #23=IFCDIRECTION((0.,0.,1.));
        #24=IFCEXTRUDEDAREASOLID(#22,#21,#23,500.);
        #25=IFCSHAPEREPRESENTATION($,'Body','SweptSolid',(#24));
        #26=IFCREPRESENTATIONMAP(#21,#25);
        #27=IFCVALVETYPE('0000000000000000000004',$,'DN150 gate valve',$,$,$,(#26),$,$,.ISOLATING.);
        #28=IFCWALLTYPE('0000000000000000000005',$,'Wall',$,$,$,$,$,$,.STANDARD.);
        ENDSEC;
        END-ISO-10303-21;
        """
        let lib = try IFCCatalogReader.read(text: text)
        XCTAssertEqual(lib.name, "Vendor parts")
        XCTAssertEqual(lib.metersPerUnit, 0.001)
        XCTAssertEqual(lib.pipes.count, 1)
        XCTAssertEqual(lib.pipes[0].innerDiameter, 150); XCTAssertEqual(lib.pipes[0].wallThickness, 10); XCTAssertEqual(lib.pipes[0].nominalSize, "DN150")
        XCTAssertEqual(lib.structures.types.map(\.name), ["DN150 gate valve"])                    // the wall type is not a part
        XCTAssertEqual(lib.structures.types[0].category, .valve)
        let b = try XCTUnwrap(CatalogSolid.bounds(lib.structures.types[0].solids))
        XCTAssertEqual(b.max.x - b.min.x, 400, accuracy: 1e-6); XCTAssertEqual(b.max.z - b.min.z, 500, accuracy: 1e-6)
        var p = Project(name: "T", linearUnit: .meter)
        p.addCatalog(lib)
        XCTAssertEqual(p.pipeCatalog.types.last?.innerDiameter ?? 0, 0.15, accuracy: 1e-12)
    }
}

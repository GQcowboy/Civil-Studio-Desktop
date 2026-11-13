import Foundation

// A small description language for DWG records: an ordered list of typed
// fields that can both read a record into values and write values back as
// the same bits. The header variables and every object the writer makes are
// described this way, so the same description is proved on real drawings
// (read, write back, compare) before it is used to write new ones.

enum DWGValue: Equatable {
    case int(Int)
    case real(Double)
    case text(String)
    /// A handle reference: its code and value.
    case handle(Int, UInt64)
    case list([[DWGValue]])

    var int: Int { if case .int(let v) = self { return v } else { return 0 } }
    var real: Double { if case .real(let v) = self { return v } else { return 0 } }
    var text: String { if case .text(let v) = self { return v } else { return "" } }
    var handleValue: UInt64 { if case .handle(_, let v) = self { return v } else { return 0 } }
}

indirect enum DWGField {
    case b, bb, bs, bl, bd, rc, rs, rl, rd, tv
    /// Four plain bits.
    case bits4
    /// A handle reference, kept in the data stream (the header) or in the handle stream (objects).
    case h
    /// Fields repeated as many times as an earlier field says.
    case repeated(countOf: String, [(String, DWGField)])
    /// Fields present only when an earlier field has a value.
    case when(String, equals: Int, [(String, DWGField)])
    /// Bytes repeated as many times as an earlier field says.
    case bytes(countOf: String)
    /// A set number of bytes.
    case fixedBytes(Int)
    /// Non-zero bytes up to a zero byte; the value is how many there were.
    case untilZero
    /// A double stored as a patch over an earlier field's value (0 when that field is absent).
    case dd(String)
    /// A double stored as a patch over 1.
    case ddOne
    /// A thickness: one bit when it is zero.
    case bt
    /// An extrusion direction: one bit when it is +Z (no rows), else one row of x, y, z.
    case be
    /// Fields present when an earlier field has (or has not) a bit set.
    case mask(String, Int, set: Bool, [(String, DWGField)])
    /// A lightweight polyline's points: the first whole, each later one a patch over the one before. Rows of x, y.
    case points(countOf: String)
}

struct DWGSchema {
    var fields: [(String, DWGField)]

    init(_ fields: [(String, DWGField)]) { self.fields = fields }

    /// Reads a record. `handles` is where handle references come from; nil = from the data itself.
    func read(_ data: inout DWGBits, handles: inout DWGBits?) -> [String: DWGValue] {
        var out: [String: DWGValue] = [:]
        read(fields, &data, &handles, into: &out)
        return out
    }

    private func read(_ list: [(String, DWGField)], _ d: inout DWGBits, _ h: inout DWGBits?, into out: inout [String: DWGValue]) {
        for (name, f) in list {
            switch f {
            case .b: out[name] = .int(d.bit())
            case .bb: out[name] = .int(d.bits(2))
            case .bits4: out[name] = .int(d.bits(4))
            case .bs: out[name] = .int(d.bs())
            case .bl: out[name] = .int(d.bl())
            case .bd: out[name] = .real(d.bd())
            case .rc: out[name] = .int(Int(d.rc()))
            case .rs: out[name] = .int(d.rs())
            case .rl: out[name] = .int(d.rl())
            case .rd: out[name] = .real(d.rd())
            case .tv:
                // AutoCAD ends text with a zero byte counted in its length; other programs leave it off. Kept as found.
                var probe = d
                let n = probe.bs()
                var last: UInt8 = 1
                if n > 0, n * 8 <= probe.remaining { probe.skipBytes(n - 1); last = probe.rc() }
                out[name] = .text(d.tv() + (last == 0 ? "\0" : ""))
            case .h:
                if h != nil { let v = h!.handle(); out[name] = .handle(v.code, v.value) }
                else { let v = d.handle(); out[name] = .handle(v.code, v.value) }
            case .repeated(let countName, let inner):
                var rows: [[DWGValue]] = []
                for _ in 0..<max(0, min(out[countName]?.int ?? 0, 100_000)) {
                    var row: [String: DWGValue] = [:]
                    read(inner, &d, &h, into: &row)
                    rows.append(inner.map { row[$0.0] ?? .int(0) })
                    if d.overflow { break }
                }
                out[name] = .list(rows)
            case .when(let key, let value, let inner):
                if out[key]?.int == value { read(inner, &d, &h, into: &out) }
            case .bytes(let countName):
                var row: [DWGValue] = []
                for _ in 0..<max(0, min(out[countName]?.int ?? 0, 10_000_000)) { row.append(.int(Int(d.rc()))) }
                out[name] = .list([row])
            case .fixedBytes(let n):
                var row: [DWGValue] = []
                for _ in 0..<n { row.append(.int(Int(d.rc()))) }
                out[name] = .list([row])
            case .untilZero:
                var n = 0
                while d.rc() != 0, !d.overflow, n < 1_000_000 { n += 1 }
                out[name] = .int(n)
            case .dd(let other): out[name] = .real(d.dd(out[other]?.real ?? 0))
            case .ddOne: out[name] = .real(d.dd(1))
            case .bt: out[name] = .real(d.bt())
            case .be:
                // Kept as written: no rows for the one-bit +Z, a row when the direction is spelled out.
                if d.bit() == 1 { out[name] = .list([]) }
                else { let n = d.bd3(); out[name] = .list([[.real(n.0), .real(n.1), .real(n.2)]]) }
            case .mask(let key, let mask, let set, let inner):
                if ((out[key]?.int ?? 0) & mask != 0) == set { read(inner, &d, &h, into: &out) }
            case .points(let countName):
                var rows: [[DWGValue]] = []
                var last = (0.0, 0.0)
                for i in 0..<max(0, min(out[countName]?.int ?? 0, 20_000_000)) {
                    last = i == 0 ? d.rd2() : (d.dd(last.0), d.dd(last.1))
                    rows.append([.real(last.0), .real(last.1)])
                    if d.overflow { break }
                }
                out[name] = .list(rows)
            }
        }
    }

    /// Writes a record. Handle references go to `handles`, or into the data when it is nil.
    func write(_ values: [String: DWGValue], data: inout DWGBitWriter, handles: inout DWGBitWriter?) {
        write(fields, values, &data, &handles)
    }

    private func write(_ list: [(String, DWGField)], _ v: [String: DWGValue], _ d: inout DWGBitWriter, _ h: inout DWGBitWriter?) {
        for (name, f) in list {
            let value = v[name]
            switch f {
            case .b: d.bit(value?.int ?? 0)
            case .bb: d.bits(value?.int ?? 0, 2)
            case .bits4: d.bits(value?.int ?? 0, 4)
            case .bs: d.bs(value?.int ?? 0)
            case .bl: d.bl(value?.int ?? 0)
            case .bd: d.bd(value?.real ?? 0)
            case .rc: d.rc(UInt8(truncatingIfNeeded: value?.int ?? 0))
            case .rs: d.rs(value?.int ?? 0)
            case .rl: d.rl(value?.int ?? 0)
            case .rd: d.rd(value?.real ?? 0)
            case .tv: d.tv(value?.text ?? "")
            case .h:
                var code = 0
                var id: UInt64 = 0
                if case .handle(let c, let x)? = value { code = c; id = x }
                if h != nil { h!.handle(code, id) } else { d.handle(code, id) }
            case .repeated(_, let inner):
                guard case .list(let rows)? = value else { continue }
                for row in rows {
                    var named: [String: DWGValue] = [:]
                    for (i, field) in inner.enumerated() where i < row.count { named[field.0] = row[i] }
                    write(inner, named, &d, &h)
                }
            case .when(let key, let wanted, let inner):
                if (v[key]?.int ?? 0) == wanted { write(inner, v, &d, &h) }
            case .bytes:
                guard case .list(let rows)? = value, let row = rows.first else { continue }
                for b in row { d.rc(UInt8(truncatingIfNeeded: b.int)) }
            case .fixedBytes(let n):
                var row: [DWGValue] = []
                if case .list(let rows)? = value, let r = rows.first { row = r }
                for i in 0..<n { d.rc(UInt8(truncatingIfNeeded: i < row.count ? row[i].int : 0)) }
            case .untilZero:
                for _ in 0..<(value?.int ?? 0) { d.rc(1) }
                d.rc(0)
            case .dd(let other): d.dd(value?.real ?? 0, default: v[other]?.real ?? 0)
            case .ddOne: d.dd(value?.real ?? 1, default: 1)
            case .bt: d.bt(value?.real ?? 0)
            case .be:
                if case .list(let rows)? = value, let r = rows.first, r.count == 3 { d.bit(0); d.bd3((r[0].real, r[1].real, r[2].real)) }
                else { d.bit(1) }
            case .mask(let key, let mask, let set, let inner):
                if ((v[key]?.int ?? 0) & mask != 0) == set { write(inner, v, &d, &h) }
            case .points:
                guard case .list(let rows)? = value else { continue }
                var last = (0.0, 0.0)
                for (i, row) in rows.enumerated() where row.count == 2 {
                    let p = (row[0].real, row[1].real)
                    if i == 0 { d.rd2(p) } else { d.dd(p.0, default: last.0); d.dd(p.1, default: last.1) }
                    last = p
                }
            }
        }
    }

    // MARK: Shorthand for writing descriptions

    static func named(_ names: String, _ f: DWGField) -> [(String, DWGField)] { names.split(separator: " ").map { (String($0), f) } }
    static func point3(_ name: String) -> [(String, DWGField)] { [(name + ".x", .bd), (name + ".y", .bd), (name + ".z", .bd)] }
    static func point2(_ name: String) -> [(String, DWGField)] { [(name + ".x", .rd), (name + ".y", .rd)] }
}

extension DWGSchema {
    /// One space's limits, extents and coordinate system in the header (paper space, then model space).
    static func space(_ p: String) -> [(String, DWGField)] {
        point3(p + "INSBASE") + point3(p + "EXTMIN") + point3(p + "EXTMAX") + point2(p + "LIMMIN") + point2(p + "LIMMAX")
            + [(p + "ELEVATION", .bd)] + point3(p + "UCSORG") + point3(p + "UCSXDIR") + point3(p + "UCSYDIR")
            + [(p + "UCSNAME", .h), (p + "UCSORTHOREF", .h), (p + "UCSORTHOVIEW", .bs), (p + "UCSBASE", .h)]
            + point3(p + "UCSORGTOP") + point3(p + "UCSORGBOTTOM") + point3(p + "UCSORGLEFT") + point3(p + "UCSORGRIGHT") + point3(p + "UCSORGFRONT") + point3(p + "UCSORGBACK")
    }

    /// The dimension variables, as they sit in the header and (after its name) in a dimension style.
    static let dimensionValues: [(String, DWGField)] =
        named("DIMPOST DIMAPOST", .tv)
        + named("DIMSCALE DIMASZ DIMEXO DIMDLI DIMEXE DIMRND DIMDLE DIMTP DIMTM", .bd)
        + named("DIMTOL DIMLIM DIMTIH DIMTOH DIMSE1 DIMSE2", .b) + named("DIMTAD DIMZIN DIMAZIN", .bs)
        + named("DIMTXT DIMCEN DIMTSZ DIMALTF DIMLFAC DIMTVP DIMTFAC DIMGAP DIMALTRND", .bd)
        + [("DIMALT", .b), ("DIMALTD", .bs)] + named("DIMTOFL DIMSAH DIMTIX DIMSOXD", .b)
        + named("DIMCLRD DIMCLRE DIMCLRT", .bs)
        + named("DIMADEC DIMDEC DIMTDEC DIMALTU DIMALTTD DIMAUNIT DIMFRAC DIMLUNIT DIMDSEP DIMTMOVE DIMJUST", .bs)
        + named("DIMSD1 DIMSD2", .b) + named("DIMTOLJ DIMTZIN DIMALTZ DIMALTTZ", .bs) + [("DIMUPT", .b), ("DIMATFIT", .bs)]

    /// The header variables of an AutoCAD 2000 drawing, in file order.
    static let header2000 = DWGSchema(
        named("unknown1 unknown2 unknown3 unknown4", .bd) + named("unknownText1 unknownText2 unknownText3 unknownText4", .tv)
        + named("unknownLong1 unknownLong2", .bl) + [("currentViewport", .h)]
        + named("DIMASO DIMSHO PLINEGEN ORTHOMODE REGENMODE FILLMODE QTEXTMODE PSLTSCALE LIMCHECK USRTIMER SKPOLY ANGDIR SPLFRAME MIRRTEXT WORLDVIEW TILEMODE PLIMCHECK VISRETAIN DISPSILH PELLIPSE", .b)
        + named("PROXYGRAPHICS TREEDEPTH LUNITS LUPREC AUNITS AUPREC ATTMODE PDMODE USERI1 USERI2 USERI3 USERI4 USERI5 SPLINESEGS SURFU SURFV SURFTYPE SURFTAB1 SURFTAB2 SPLINETYPE SHADEDGE SHADEDIF UNITMODE MAXACTVP ISOLINES CMLJUST TEXTQLTY", .bs)
        + named("LTSCALE TEXTSIZE TRACEWID SKETCHINC FILLETRAD THICKNESS ANGBASE PDSIZE PLINEWID USERR1 USERR2 USERR3 USERR4 USERR5 CHAMFERA CHAMFERB CHAMFERC CHAMFERD FACETRES CMLSCALE CELTSCALE", .bd)
        + [("MENUNAME", .tv)]
        + named("TDCREATE.day TDCREATE.ms TDUPDATE.day TDUPDATE.ms TDINDWG.day TDINDWG.ms TDUSRTIMER.day TDUSRTIMER.ms", .bl)
        + [("CECOLOR", .bs)]
        + named("HANDSEED CLAYER TEXTSTYLE CELTYPE DIMSTYLE CMLSTYLE", .h)
        + [("PSVPSCALE", .bd)]
        + space("P") + space("")
        + dimensionValues
        + named("DIMTXSTY DIMLDRBLK DIMBLK DIMBLK1 DIMBLK2", .h) + named("DIMLWD DIMLWE", .bs)
        + named("BLOCK_CONTROL LAYER_CONTROL STYLE_CONTROL LTYPE_CONTROL VIEW_CONTROL UCS_CONTROL VPORT_CONTROL APPID_CONTROL DIMSTYLE_CONTROL VP_ENT_HDR_CONTROL", .h)
        + named("DICTIONARY_ACAD_GROUP DICTIONARY_ACAD_MLINESTYLE DICTIONARY_NAMED_OBJECTS", .h)
        + named("TSTACKALIGN TSTACKSIZE", .bs) + named("HYPERLINKBASE STYLESHEET", .tv)
        + named("DICTIONARY_LAYOUTS DICTIONARY_PLOTSETTINGS DICTIONARY_PLOTSTYLES", .h)
        + [("FLAGS", .bl), ("INSUNITS", .bs), ("CEPSNTYPE", .bs), ("CPSNID?", .when("CEPSNTYPE", equals: 3, [("CPSNID", .h)]))]
        + named("FINGERPRINTGUID VERSIONGUID", .tv)
        + named("BLOCK_RECORD_PAPER_SPACE BLOCK_RECORD_MODEL_SPACE LTYPE_BYLAYER LTYPE_BYBLOCK LTYPE_CONTINUOUS", .h)
        + named("trailing1 trailing2 trailing3 trailing4", .bs)
    )
}

// MARK: - Objects of an AutoCAD 2000 drawing

extension DWGSchema {
    /// What every table record starts with after its reactor count: its name and reference flags.
    static let tableStart: [(String, DWGField)] = [("reactors", .bl), ("name", .tv), ("flag64", .b), ("xrefIndex", .bs), ("xrefDependent", .b)]
    /// The handles every non-entity object starts with: its owner, its reactors, its extension dictionary.
    static let objectHandles: [(String, DWGField)] = [("owner", .h), ("reactorHandles", .repeated(countOf: "reactors", [("reactor", .h)])), ("dictionary", .h)]

    /// A table's control object: how many records, then their handles. The block table also names model and
    /// paper space, the linetype table ByBlock and ByLayer.
    static func control(extra: [String] = [], more: [(String, DWGField)] = []) -> DWGSchema {
        DWGSchema([("reactors", .bl), ("count", .bl)] + more + [("null", .h), ("dictionary", .h), ("entries", .repeated(countOf: "count", [("entry", .h)]))] + extra.map { ($0, DWGField.h) })
    }

    static let layer = DWGSchema(tableStart + [("flags", .bs), ("color", .bs)] + objectHandles + named("xref plotStyle linetype", .h))

    static let style = DWGSchema(tableStart + named("vertical shapeFile", .b) + named("fixedHeight widthFactor oblique", .bd) + [("generation", .rc), ("lastHeight", .bd)]
                                 + named("font bigFont", .tv) + objectHandles + [("xref", .h)])

    static let linetype = DWGSchema(tableStart + [("description", .tv), ("patternLength", .bd), ("alignment", .rc), ("dashCount", .rc),
                                                  ("dashes", .repeated(countOf: "dashCount", [("length", .bd), ("shape", .bs), ("x", .rd), ("y", .rd), ("scale", .bd), ("rotation", .bd), ("shapeFlag", .bs)])),
                                                  ("strings", .fixedBytes(256))]
                                    + objectHandles + [("xref", .h), ("shapeFiles", .repeated(countOf: "dashCount", [("shapeFile", .h)]))])

    static let appID = DWGSchema(tableStart + [("unknown", .rc)] + objectHandles + [("xref", .h)])

    static let dimensionStyle = DWGSchema(tableStart + dimensionValues + named("DIMLWD DIMLWE", .bs) + [("unknown", .b)]
                                          + objectHandles + named("xref DIMTXSTY DIMLDRBLK DIMBLK DIMBLK1 DIMBLK2", .h))

    static let viewport = DWGSchema(tableStart + named("viewHeight aspect", .bd) + point2("center") + point3("target") + point3("direction")
                                    + named("twist lens frontClip backClip", .bd) + [("viewMode", .bits4), ("renderMode", .rc)] + point2("lowerLeft") + point2("upperRight")
                                    + [("ucsFollow", .b), ("circleZoom", .bs), ("fastZoom", .b), ("ucsIcon", .bb), ("gridOn", .b)] + point2("gridSpacing")
                                    + [("snapOn", .b), ("snapStyle", .b), ("snapIsoPair", .bs), ("snapRotation", .bd)] + point2("snapBase") + point2("snapSpacing")
                                    + [("unknown", .b), ("ucsPerViewport", .b)] + point3("ucsOrigin") + point3("ucsX") + point3("ucsY") + [("ucsElevation", .bd), ("ucsOrthoView", .bs)]
                                    + objectHandles + named("xref baseUCS namedUCS", .h))

    static let blockHeader = DWGSchema(tableStart + named("anonymous hasAttributes isXref isOverlay loaded", .b) + point3("base")
                                       + [("xrefPath", .tv), ("inserts", .untilZero), ("description", .tv), ("previewSize", .bl), ("preview", .bytes(countOf: "previewSize"))]
                                       + objectHandles + named("null blockEntity", .h)
                                       + [("ownEntities", .when("isXref", equals: 0, [("unlessOverlay", .when("isOverlay", equals: 0, named("firstEntity lastEntity", .h)))]))]
                                       + [("endBlock", .h), ("insertHandles", .repeated(countOf: "inserts", [("insert", .h)])), ("layout", .h)])

    static let dictionary = DWGSchema([("reactors", .bl), ("count", .bl), ("cloning", .bs), ("hardOwner", .rc), ("names", .repeated(countOf: "count", [("name", .tv)]))]
                                      + objectHandles + [("items", .repeated(countOf: "count", [("item", .h)]))])
    static let dictionaryWithDefault = DWGSchema(dictionary.fields + [("default", .h)])

    static let multilineStyle = DWGSchema([("reactors", .bl), ("name", .tv), ("description", .tv), ("flags", .bs), ("fillColor", .bs), ("startAngle", .bd), ("endAngle", .bd), ("lineCount", .rc),
                                           ("lines", .repeated(countOf: "lineCount", [("offset", .bd), ("color", .bs), ("linetype", .bs)]))] + objectHandles)

    static let placeholder = DWGSchema([("reactors", .bl)] + objectHandles)

    static let dictionaryVariable = DWGSchema([("reactors", .bl), ("schema", .rc), ("value", .tv)] + objectHandles)

    static let layout = DWGSchema([("reactors", .bl)] + named("pageSetup printer", .tv) + [("plotFlags", .bs)] + named("marginLeft marginBottom marginRight marginTop paperWidth paperHeight", .bd)
                                  + [("paperSize", .tv), ("plotOriginX", .bd), ("plotOriginY", .bd), ("paperUnits", .bs), ("plotRotation", .bs), ("plotType", .bs)]
                                  + named("windowMinX windowMinY windowMaxX windowMaxY", .bd) + [("plotView", .tv)] + named("realUnits drawingUnits", .bd)
                                  + [("styleSheet", .tv), ("scaleType", .bs), ("scaleFactor", .bd), ("imageOriginX", .bd), ("imageOriginY", .bd)]
                                  + [("layoutName", .tv), ("tabOrder", .bl), ("layoutFlags", .bs)] + point3("ucsOrigin") + point2("limitsMin") + point2("limitsMax") + point3("insertion")
                                  + point3("ucsX") + point3("ucsY") + [("elevation", .bd), ("orthoView", .bs)] + point3("extentsMin") + point3("extentsMax")
                                  + objectHandles + named("blockRecord lastViewport baseUCS namedUCS", .h))

    /// What every entity starts with after its extended data, and the handles that go with it.
    static let entityStart: [(String, DWGField)] = [("graphics", .b), ("graphicsData", .when("graphics", equals: 1, [("graphicsSize", .rl), ("graphicsBytes", .bytes(countOf: "graphicsSize"))])), ("mode", .bb), ("reactors", .bl), ("noLinks", .b), ("color", .bs), ("linetypeScale", .bd),
                                                    ("linetypeFlags", .bb), ("plotStyleFlags", .bb), ("invisible", .bs), ("lineweight", .rc)]
    static let entityHandles: [(String, DWGField)] = [("ownerHandle", .when("mode", equals: 0, [("owner", .h)])), ("reactorHandles", .repeated(countOf: "reactors", [("reactor", .h)])), ("dictionary", .h),
                                                      ("links", .when("noLinks", equals: 0, named("previous next", .h))), ("layer", .h),
                                                      ("linetypeHandle", .when("linetypeFlags", equals: 3, [("linetype", .h)])), ("plotStyleHandle", .when("plotStyleFlags", equals: 3, [("plotStyle", .h)]))]

    static let block = DWGSchema(entityStart + [("name", .tv)] + entityHandles)
    static let endBlock = DWGSchema(entityStart + entityHandles)

    static func entity(_ own: [(String, DWGField)], handles: [(String, DWGField)] = []) -> DWGSchema { DWGSchema(entityStart + own + entityHandles + handles) }

    static let line = entity([("flat", .b), ("x1", .rd), ("x2", .dd("x1")), ("y1", .rd), ("y2", .dd("y1")), ("z", .when("flat", equals: 0, [("z1", .rd), ("z2", .dd("z1"))])),
                              ("thickness", .bt), ("extrusion", .be)])
    static let point = entity(point3("p") + [("thickness", .bt), ("extrusion", .be), ("xAxisAngle", .bd)])
    static let circle = entity(point3("center") + [("radius", .bd), ("thickness", .bt), ("extrusion", .be)])
    static let arc = entity(point3("center") + [("radius", .bd), ("thickness", .bt), ("extrusion", .be), ("start", .bd), ("end", .bd)])
    static let ray = entity(point3("p") + point3("direction"))

    /// TEXT: a flag byte says which values are left out because they have their usual value.
    static let textValues: [(String, DWGField)] = [
        ("flags", .rc), ("elevation?", .mask("flags", 1, set: false, [("elevation", .rd)])), ("x", .rd), ("y", .rd),
        ("alignment?", .mask("flags", 2, set: false, [("alignX", .dd("x")), ("alignY", .dd("y"))])), ("extrusion", .be), ("thickness", .bt),
        ("oblique?", .mask("flags", 4, set: false, [("oblique", .rd)])), ("rotation?", .mask("flags", 8, set: false, [("rotation", .rd)])), ("height", .rd),
        ("width?", .mask("flags", 0x10, set: false, [("widthFactor", .rd)])), ("value", .tv),
        ("generation?", .mask("flags", 0x20, set: false, [("generation", .bs)])), ("horizontal?", .mask("flags", 0x40, set: false, [("horizontal", .bs)])),
        ("vertical?", .mask("flags", 0x80, set: false, [("vertical", .bs)])),
    ]
    static let text = entity(textValues, handles: [("style", .h)])
    static let attribute = entity(textValues + [("tag", .tv), ("fieldLength", .bs), ("attributeFlags", .rc)], handles: [("style", .h)])
    static let attributeDefinition = entity(textValues + [("tag", .tv), ("fieldLength", .bs), ("attributeFlags", .rc), ("prompt", .tv)], handles: [("style", .h)])

    static let insert = entity(point3("p") + [("scaleFlags", .bb),
                                              ("scale0", .when("scaleFlags", equals: 0, [("sx", .rd), ("sy", .dd("sx")), ("sz", .dd("sx"))])),
                                              ("scale1", .when("scaleFlags", equals: 1, [("sy", .ddOne), ("sz", .ddOne)])),
                                              ("scale2", .when("scaleFlags", equals: 2, [("sx", .rd)])),
                                              ("rotation", .bd)] + point3("extrusion") + [("hasAttributes", .b)],
                               handles: [("block", .h), ("attributes", .when("hasAttributes", equals: 1, named("firstAttribute lastAttribute seqend", .h)))])

    static let lightPolyline = entity([("flags", .bs), ("width?", .mask("flags", 4, set: true, [("width", .bd)])), ("elevation?", .mask("flags", 8, set: true, [("elevation", .bd)])),
                                       ("thickness?", .mask("flags", 2, set: true, [("thickness", .bd)])), ("normal?", .mask("flags", 1, set: true, point3("normal"))),
                                       ("count", .bl), ("bulges?", .mask("flags", 16, set: true, [("bulgeCount", .bl)])), ("widths?", .mask("flags", 32, set: true, [("widthCount", .bl)])),
                                       ("points", .points(countOf: "count")), ("bulges", .repeated(countOf: "bulgeCount", [("bulge", .bd)])),
                                       ("widths", .repeated(countOf: "widthCount", [("start", .bd), ("end", .bd)]))])

    static let polyline2D = entity([("flags", .bs), ("curveType", .bs), ("startWidth", .bd), ("endWidth", .bd), ("thickness", .bt), ("elevation", .bd), ("extrusion", .be)],
                                   handles: named("firstVertex lastVertex seqend", .h))
    static let polyline3D = entity([("splineFlags", .rc), ("closedFlags", .rc)], handles: named("firstVertex lastVertex seqend", .h))
    static let vertex3D = entity([("flags", .rc)] + point3("p"))
    static let sequenceEnd = entity([])

    static let face = entity([("noFlags", .b), ("flat", .b), ("x1", .rd), ("y1", .rd), ("z1?", .when("flat", equals: 0, [("z1", .rd)])),
                              ("x2", .dd("x1")), ("y2", .dd("y1")), ("z2", .dd("z1")), ("x3", .dd("x2")), ("y3", .dd("y2")), ("z3", .dd("z2")),
                              ("x4", .dd("x3")), ("y4", .dd("y3")), ("z4", .dd("z3")), ("invisible?", .when("noFlags", equals: 0, [("invisibleEdges", .bs)]))])

    /// The part of an entity between its shared start and its handles, for the types whose body is the same in
    /// later versions of the format: used to check those descriptions on drawings newer than AutoCAD 2000.
    static func body(_ type: Int) -> DWGSchema? {
        guard [0x13, 0x1B, 0x12, 0x11, 0x28, 0x29, 0x4D, 0x0B, 0x1C, 1, 2, 3, 7, 0x10].contains(type), let whole = byType[type] else { return nil }
        let own = whole.fields.dropFirst(entityStart.count)
        let end = own.firstIndex { $0.0 == "ownerHandle" } ?? own.endIndex
        var fields = Array(own[..<end])
        // From 2004 on an insert and a polyline count what they own instead of naming the first and last.
        if type == 7 { fields.append(("owned?", .when("hasAttributes", equals: 1, [("ownedCount", .bl)]))) }
        if type == 0x10 { fields.append(("ownedCount", .bl)) }
        return DWGSchema(fields)
    }

    /// The description of each object type the writer makes, by type number; custom classes by their DXF name.
    static let byType: [Int: DWGSchema] = [
        0x30: control(extra: ["modelSpace", "paperSpace"]), 0x32: control(), 0x34: control(), 0x38: control(extra: ["byBlock", "byLayer"]),
        0x3C: control(), 0x3E: control(), 0x40: control(), 0x42: control(), 0x44: control(more: [("more", .rc)]), 0x46: control(),
        0x33: layer, 0x35: style, 0x39: linetype, 0x43: appID, 0x45: dimensionStyle, 0x41: viewport, 0x31: blockHeader,
        0x2A: dictionary, 0x49: multilineStyle, 0x50: placeholder, 4: block, 5: endBlock,
        0x13: line, 0x1B: point, 0x12: circle, 0x11: arc, 0x28: ray, 0x29: ray, 1: text, 2: attribute, 3: attributeDefinition, 7: insert,
        0x4D: lightPolyline, 0x0F: polyline2D, 0x10: polyline3D, 0x0B: vertex3D, 6: sequenceEnd, 0x1C: face,
    ]
    static let byClass: [String: DWGSchema] = ["ACDBDICTIONARYWDFLT": dictionaryWithDefault, "ACDBPLACEHOLDER": placeholder, "LAYOUT": layout, "DICTIONARYVAR": dictionaryVariable]
}

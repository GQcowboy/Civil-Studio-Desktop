import Foundation

// Reports for agents: the same reports the app's Reports tab makes, returned as
// text and, when asked, saved as a PDF or a CSV file.

extension AgentToolbox {
    /// Where a report file goes: the path given ("~" allowed; a bare name lands beside the drawing), or, for
    /// "auto", the report's own name beside the drawing (in Documents when the drawing has not been saved).
    static func reportURL(_ wanted: String, report: ReportDocument, ext: String, host: AgentHost) -> URL {
        let folder = host.drawingURL?.deletingLastPathComponent() ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let trimmed = wanted.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.lowercased() == "auto" || trimmed.lowercased() == "true" { return folder.appendingPathComponent(report.fileName + "." + ext) }
        let expanded = (trimmed as NSString).expandingTildeInPath
        var url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : folder.appendingPathComponent(expanded)
        if url.pathExtension.lowercased() != ext { url.appendPathExtension(ext) }
        return url
    }

    static func reportTools(host: AgentHost) -> [AgentTool] {
        [
            AgentTool(name: "create_report", title: "Make a report",
                      description: "Makes one of the drawing's reports and returns it as text. \"volumes\": cut, fill and net between a base surface and a comparison surface. \"takeoff\": a pipe network's pipes and structures by type. \"trench\": trench excavation, bedding and backfill for a network. \"corridor\": a corridor's earthwork by station. \"parcel\": a parcel's area and courses. \"alignment\": an alignment's lines and curves with their stations. Volumes are in the drawing's volume unit (get_drawing says which; set_unit changes it). When the user wants a file, give pdf (or csv) a path, or \"auto\" to save it beside the drawing; the result says where it was saved. \"hardscape\": areas and the volume, weight and cost of every course of the hardscapes (paved areas built from superlines). \"formwork\": form boards, stakes and a cut list for the concrete hardscapes, from a formwork template.",
                      inputSchema: Schema.object(["report": ["type": "string", "enum": ["volumes", "takeoff", "trench", "corridor", "parcel", "alignment", "hardscape", "formwork"], "description": "Which report."],
                                                  "base": Schema.string("volumes: the base (existing) surface."), "comparison": Schema.string("volumes: the comparison (proposed) surface."),
                                                  "network": Schema.string("takeoff, trench: the pipe network (may be left out when there is only one; takeoff then covers every network)."),
                                                  "corridor": Schema.string("corridor: the corridor's name (may be left out when there is only one)."),
                                                  "parcel": Schema.string("parcel: the parcel's name (may be left out when there is only one)."),
                                                  "alignment": Schema.string("alignment: the alignment's name (may be left out when there is only one)."),
                                                  "hardscape": Schema.string("hardscape, formwork: one hardscape's name (left out: all of them)."),
                                                  "template": Schema.string("formwork: the formwork template's name (left out: the first one)."),
                                                  "pdf": Schema.string("Save the report as a PDF: a file path, or \"auto\" for beside the drawing."),
                                                  "csv": Schema.string("Save the report as CSV: a file path, or \"auto\".")], required: ["report"]),
                      readOnly: true) { a in
                let p = host.project
                let report: ReportDocument
                switch a["report"]?.string?.lowercased() ?? "" {
                case "volumes", "volume":
                    let surfaces = host.reportSurfaces
                    func find(_ key: String, fallback: Int) throws -> TinSurface {
                        if let name = a[key]?.string, !name.isEmpty {
                            guard let s = surfaces.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                                throw AgentToolError("There is no surface called \"\(name)\". There are: " + surfaces.map(\.name).joined(separator: ", ") + ".")
                            }
                            return s
                        }
                        guard surfaces.count == 2 else { throw AgentToolError("Say which surfaces: base and comparison. There are: " + surfaces.map(\.name).joined(separator: ", ") + ".") }
                        return surfaces[fallback]
                    }
                    let base = try find("base", fallback: 0), comparison = try find("comparison", fallback: 1)
                    guard base.id != comparison.id else { throw AgentToolError("The base and comparison surfaces are the same one.") }
                    guard let result = VolumeCalculator.gridVolume(base: base, comparison: comparison) else { throw AgentToolError("\(base.name) and \(comparison.name) do not overlap, so there is no volume between them.") }
                    report = .volumes(base: base, comparison: comparison, result: result, project: p)
                case "takeoff":
                    guard !p.pipeNetworks.isEmpty else { throw AgentToolError("The drawing has no pipe network.") }
                    let only = try a["network"]?.string.map { [p.pipeNetworks[try networkIndex($0, in: p)].id] }
                    report = .takeoff(TakeoffReport.build(project: p, networkIDs: only.map(Set.init)), project: p)
                case "trench", "trench materials":
                    let network = p.pipeNetworks[try networkIndex(a["network"]?.string, in: p)]
                    let template = network.trenchTemplate ?? TrenchTemplate.stock(metric: p.linearUnit.isMetric)
                    report = .trench(TrenchBuilder.build(network: network, template: template, project: p, ground: ground(for: network, in: p)), project: p)
                case "corridor", "corridor volumes":
                    guard !p.corridors.isEmpty else { throw AgentToolError("The drawing has no corridor.") }
                    let corridor: Corridor
                    if let name = a["corridor"]?.string, !name.isEmpty {
                        guard let c = p.corridors.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw AgentToolError("There is no corridor called \"\(name)\". There are: " + p.corridors.map(\.name).joined(separator: ", ") + ".") }
                        corridor = c
                    } else {
                        guard p.corridors.count == 1 else { throw AgentToolError("Say which corridor: " + p.corridors.map(\.name).joined(separator: ", ") + ".") }
                        corridor = p.corridors[0]
                    }
                    let target = p.surface(id: corridor.targetSurfaceID)
                    let model = CorridorBuilder.build(corridor, project: p, targetQuery: target.map { SurfaceQuery(surface: $0) })
                    report = .corridorVolumes(name: corridor.name, target: target?.name, model: model, project: p)
                case "parcel", "parcels":
                    let parcels = p.sites.flatMap(\.parcels)
                    guard !parcels.isEmpty else { throw AgentToolError("The drawing has no parcels.") }
                    if let name = a["parcel"]?.string, !name.isEmpty {
                        guard let one = parcels.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw AgentToolError("There is no parcel called \"\(name)\". There are: " + parcels.map(\.name).joined(separator: ", ") + ".") }
                        report = .parcel(one, project: p)
                    } else {
                        guard parcels.count == 1 else { throw AgentToolError("Say which parcel: " + parcels.map(\.name).joined(separator: ", ") + ".") }
                        report = .parcel(parcels[0], project: p)
                    }
                case "alignment", "alignments":
                    guard !p.alignments.isEmpty else { throw AgentToolError("The drawing has no alignments.") }
                    let one: Alignment
                    if let name = a["alignment"]?.string, !name.isEmpty {
                        guard let found = p.alignments.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw AgentToolError("There is no alignment called \"\(name)\". There are: " + p.alignments.map(\.name).joined(separator: ", ") + ".") }
                        one = found
                    } else {
                        guard p.alignments.count == 1 else { throw AgentToolError("Say which alignment: " + p.alignments.map(\.name).joined(separator: ", ") + ".") }
                        one = p.alignments[0]
                    }
                    report = .alignment(name: one.name, geometry: AlignmentGeometry(alignment: one), project: p)
                case "hardscape", "hardscapes", "hardscape quantities", "formwork":
                    guard !p.hardscapes.isEmpty else { throw AgentToolError("The drawing has no hardscapes.") }
                    var chosen = p.hardscapes
                    if let name = a["hardscape"]?.string, !name.isEmpty {
                        chosen = p.hardscapes.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                        guard !chosen.isEmpty else { throw AgentToolError("There is no hardscape called \"\(name)\". There are: " + p.hardscapes.map(\.name).joined(separator: ", ") + ".") }
                    }
                    let models = chosen.map { HardscapeBuilder.build($0, project: p) }
                    if a["report"]?.string?.lowercased() == "formwork" {
                        let concrete = models.filter { $0.isValid && $0.hardscape.section.isConcrete }
                        guard !concrete.isEmpty else { throw AgentToolError("None of those hardscapes is concrete, so there is nothing to form.") }
                        var template = p.formworkTemplates[0]
                        if let name = a["template"]?.string, !name.isEmpty {
                            guard let t = p.formworkTemplates.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw AgentToolError("There is no formwork template called \"\(name)\". There are: " + p.formworkTemplates.map(\.name).joined(separator: ", ") + ".") }
                            template = t
                        }
                        let takeoff = FormworkBuilder.takeoff(edges: concrete.map { FormworkBuilder.Edge(owner: $0.hardscape.name, ring: $0.ring, thickness: $0.hardscape.section.concreteThickness) }, template: template, metric: p.linearUnit.isMetric)
                        report = .formwork(takeoff, subtitle: concrete.count <= 3 ? concrete.map(\.hardscape.name).joined(separator: ", ") : "\(concrete.count) hardscapes", project: p)
                    } else {
                        report = .hardscapes(models, project: p)
                    }
                default:
                    throw AgentToolError("The reports are volumes, takeoff, trench, corridor, parcel, alignment, hardscape and formwork.")
                }

                var saved: [String] = []
                if let wanted = a["pdf"]?.string ?? (a["pdf"]?.bool == true ? "auto" : nil) {
                    #if canImport(CoreText)
                    let url = reportURL(wanted, report: report, ext: "pdf", host: host)
                    do { try ReportPDF.write(report, to: url) } catch { throw AgentToolError("The PDF could not be saved at \(url.path): \(error.localizedDescription)") }
                    saved.append("Saved as a PDF: \(url.path)")
                    #else
                    throw AgentToolError("PDF reports need macOS.")
                    #endif
                }
                if let wanted = a["csv"]?.string ?? (a["csv"]?.bool == true ? "auto" : nil) {
                    let url = reportURL(wanted, report: report, ext: "csv", host: host)
                    do { try report.csv.write(to: url, atomically: true, encoding: .utf8) } catch { throw AgentToolError("The CSV could not be saved at \(url.path): \(error.localizedDescription)") }
                    saved.append("Saved as CSV: \(url.path)")
                }
                return AgentToolResult(report.text + (saved.isEmpty ? "" : "\n\n" + saved.joined(separator: "\n")))
            },
        ]
    }
}

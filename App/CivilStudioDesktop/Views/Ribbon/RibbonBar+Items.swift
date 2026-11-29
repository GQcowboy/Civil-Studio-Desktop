import SwiftUI
import CivilCore

// What each ribbon catalog item does: the action, when it is enabled, a live
// title where one changes, and the view of each control. Items whose id is
// "cmd.NAME" and have no case here simply run that command.

extension RibbonBar {
    /// Runs a catalog button.
    func runItem(_ id: String) {
        switch id {
        case "toggle.showToolspace": viewState.showToolspace.toggle()
        case "toggle.showInspector": viewState.showInspector.toggle()
        case "sheet.eventViewer": commands.present(.eventViewer)
        case "sheet.createSurface": commands.present(.createSurface)
        case "app.importPoints": commands.importPoints()
        case "app.importLandXML": commands.importLandXML()
        case "sheet.createAlignment": commands.present(.createAlignment)
        case "sheet.createSurfaceProfile": commands.present(.createSurfaceProfile)
        case "sheet.createCorridor": commands.present(.createCorridor)
        case "sheet.createParcel": commands.present(.createParcel)
        case "sheet.createFeatureLine": commands.present(.createFeatureLine)
        case "sheet.createGrading": commands.present(.createGrading)
        case "sheet.createPipeNetwork": commands.present(.createPipeNetwork)
        case "home.create-design.more": viewState.ribbonTabID = "design"
        case "toggle.showProfileView": viewState.showProfileView.toggle()
        case "home.profile-section-views.3d-model": viewState.modelLayout = viewState.modelLayout == .plan ? .planAndModel : .plan
        case "app.zoomExtents": commands.zoomExtents()
        case "design.surfaces.from-selection": commands.present(.createSurface)
        case "sheet.createLayoutProfile": commands.present(.createLayoutProfile)
        case "sheet.createSampleLines": commands.present(.createSampleLines)
        case "sheet.createAssembly": commands.present(.createAssembly)
        case "sheet.superlinesFromObjects": commands.present(.superlinesFromObjects)
        case "design.sites.elevation-editor": if case .featureLine(let sid, let lid)? = viewState.selection { commands.present(.elevationEditor(site: sid, line: lid)) }
        case "sheet.pipeCatalog": commands.present(.pipeCatalog)
        case "sheet.structureCatalog": commands.present(.structureCatalog)
        case "app.exportPoints": commands.exportPoints()
        case "sheet.createPointGroup": commands.present(.createPointGroup)
        case "survey.cogo.line-by-bearing-bd": commands.run("LINE"); document.engine.inputText = "'BD"; document.engine.submit()
        case "sheet.descriptionKeys": commands.present(.descriptionKeys)
        case "survey.feature-codes.point-groups": if let g = document.project.pointGroups.first { viewState.selection = .pointGroup(g.id) }
        case "sheet.layerProperties": commands.present(.layerProperties)
        case "cad.layers.unisolate-thaw": commands.run("LAYUNISO"); commands.run("LAYTHW")
        case "sheet.draftingSettings": commands.present(.draftingSettings)
        case "sheet.insertBlock": commands.present(.insertBlock)
        case "sheet.xrefManager": commands.present(.xrefManager)
        case "insert.reference.reload-all": commands.reloadXref(nil)
        case "app.attachPdf": commands.attachPdf()
        case "app.replaceSelectedPdf": commands.replaceSelectedPdf()
        case "insert.pdf.underlays": viewState.showToolspace = true; viewState.toolspaceTab = 0
        case "app.importDXF": commands.importDXF()
        case "app.importIFC": commands.importIFC()
        case "app.attachPointCloud": commands.attachPointCloud()
        case "sheet.setLocation": commands.present(.setLocation)
        case "sheet.pointCloudManager": commands.present(.pointCloudManager)
        case "sheet.pointCloudCrops": commands.present(.pointCloudCrops)
        case "pointCloud.display.show-all": cloudFilter(.all)
        case "pointCloud.display.ground-only": cloudFilter(.ground)
        case "pointCloud.display.non-ground": cloudFilter(.nonGround)
        case "pointCloud.select-points.window": runPointSelect("W")
        case "pointCloud.select-points.polygon": runPointSelect("P")
        case "modify.edit-elevations.elevation-editor":
            if case .featureLine(let sid, let lid)? = viewState.selection { commands.present(.elevationEditor(site: sid, line: lid)) }
            else if let s = document.project.sites.first(where: { !$0.featureLines.isEmpty }), let fl = s.featureLines.first { viewState.selection = .featureLine(site: s.id, line: fl.id); commands.present(.elevationEditor(site: s.id, line: fl.id)) }
        case "modify.ground-data.rebuild-surface": if let id = viewState.selection?.surfaceID { commands.rebuildSurface(id) }
        case "modify.design.continue-alignment": if let id = viewState.selection?.alignmentID { viewState.tool = .alignmentLayout(alignmentID: id) }
        case "modify.design.pipe-elevations": if case .pipe(let nid, let rid)? = viewState.selection { commands.present(.pipeRunElevations(network: nid, run: rid)) }
        case "modify.design.delete": if let sel = viewState.selection { commands.delete(sel) }
        case "measure.P": document.engine.runMeasure("P")
        case "measure.D": document.engine.runMeasure("D")
        case "measure.R": document.engine.runMeasure("R")
        case "measure.A": document.engine.runMeasure("A")
        case "measure.AR": document.engine.runMeasure("AR")
        case "measure.Q": document.engine.runMeasure("Q")
        case "analyze.surfaces.surface-properties": if let id = viewState.selection?.surfaceID ?? document.project.surfaces.first?.id { commands.present(.surfaceProperties(id)) }
        case "analyze.reports.reports-tab": viewState.ribbonTabID = "reports"
        case "sheet.takeoff": commands.present(.takeoff)
        case "sheet.volumes": commands.present(.volumes)
        case "reports.volumes-and-materials.compute-materials": if let id = viewState.selection?.corridorID ?? document.project.corridors.first?.id { commands.present(.corridorVolumes(id)) }
        case "reports.design.alignment-report": if let id = document.contextAlignmentID ?? document.project.alignments.first?.id { commands.present(.alignmentProperties(id)) }
        case "reports.design.parcel-report":
            if case .parcel(_, let pid)? = viewState.selection { commands.present(.parcelReport(pid)) }
            else if let pid = document.project.sites.flatMap(\.parcels).first?.id { commands.present(.parcelReport(pid)) }
        case "sheet.stakeoutReport": commands.present(.stakeoutReport)
        case "app.exportLandXML": commands.exportLandXML()
        case "app.exportDWG": commands.exportDWG()
        case "app.exportDXF": commands.exportDXF()
        case "app.exportIFC": commands.exportIFC()
        default:
            if id.hasPrefix("cmd.") { commands.run(String(id.dropFirst(4))) }
        }
    }

    /// Whether a catalog button can be used right now.
    func isItemEnabled(_ id: String) -> Bool {
        switch id {
        case "sheet.createSurfaceProfile": return !(!hasAlignment || !hasSurface)
        case "sheet.createCorridor": return !(!hasAlignment || !hasAssembly)
        case "sheet.createGrading": return !(!hasFeatureLine)
        case "cmd.CREATEQUICKPROFILE": return !(document.project.surfaces.isEmpty && document.project.pointClouds.isEmpty)
        case "design.surfaces.from-selection": return !(commands.definitionFromSelection().isEmpty)
        case "sheet.createLayoutProfile": return !(!hasAlignment)
        case "sheet.createSampleLines": return !(!hasAlignment)
        case "design.sites.elevation-editor": return !({ if case .featureLine = viewState.selection { return false } else { return true } }())
        case "cmd.TRENCHTEMPLATE": return !(!hasNetwork)
        case "cmd.HARDSCAPE": return hasFeatureLine || !document.project.hardscapes.isEmpty
        case "cmd.HARDSCAPEREPORT", "cmd.HARDSCAPESURFACE": return !document.project.hardscapes.isEmpty
        case "cmd.FORMWORK": return document.project.hardscapes.contains { $0.section.isConcrete }
        case "app.exportPoints": return !(!hasPoints)
        case "cmd.APPLYDESCKEYS": return !(!hasPoints)
        case "app.replaceSelectedPdf": return !(document.project.pdfUnderlays.isEmpty)
        case "cmd.POINTCLOUDRELOAD": return !(!hasCloud)
        case "cmd.POINTCLOUDDETACH": return !(!hasCloud)
        case "cmd.POINTCLOUDEXPORT": return !(!hasCloud)
        case "cmd.POINTCLOUDSTYLE": return !(!hasCloud)
        case "pointCloud.display.show-all": return !(!hasCloud)
        case "pointCloud.display.ground-only": return !(!hasCloud)
        case "pointCloud.display.non-ground": return !(!hasCloud)
        case "cmd.POINTCLOUDCLASSES": return !(!hasCloud)
        case "cmd.POINTCLOUDDENSITY": return !(!hasCloud)
        case "cmd.POINTCLOUDCROP": return !(!hasCloud)
        case "cmd.POINTCLOUDUNCROP": return !(!hasCloud)
        case "cmd.POINTCLOUDSELECT": return !(!hasCloud)
        case "pointCloud.select-points.window": return !(!hasCloud)
        case "pointCloud.select-points.polygon": return !(!hasCloud)
        case "cmd.POINTCLOUDDESELECT": return !(!hasPointSelection)
        case "cmd.POINTCLOUDDELETEPOINTS": return !(!hasPointSelection)
        case "cmd.POINTCLOUDPOINTSTOLAYER": return !(!hasPointSelection)
        case "cmd.POINTCLOUDKEEPPOINTS": return !(!hasPointSelection)
        case "cmd.POINTCLOUDSPLITPOINTS": return !(!hasPointSelection)
        case "cmd.POINTCLOUDCLASSIFYSELECTION": return !(!hasPointSelection)
        case "cmd.POINTCLOUDCREATEPOINT": return !(!hasCloud)
        case "cmd.POINTCLOUDEXTRACTEDGE": return !(!hasCloud)
        case "cmd.POINTCLOUDEXTRACTCORNER": return !(!hasCloud)
        case "cmd.POINTCLOUDEXTRACTCENTERLINE": return !(!hasCloud)
        case "cmd.CREATESURFACEFROMPOINTCLOUD": return !(!hasCloud)
        case "cmd.POINTCLOUDCLASSIFYGROUND": return !(!hasCloud || !hasSurface)
        case "cmd.POINTCLOUDCLASSIFY": return !(!hasCloud)
        case "modify.edit-elevations.elevation-editor": return !(!hasFeatureLine)
        case "modify.ground-data.rebuild-surface": return !(viewState.selection?.surfaceID == nil)
        case "modify.design.continue-alignment": return !(viewState.selection?.alignmentID == nil)
        case "modify.design.pipe-elevations": return !({ if case .pipe = viewState.selection { return false } else { return true } }())
        case "modify.design.delete": return !(viewState.selection == nil)
        case "analyze.surfaces.surface-properties": return !(!hasSurface)
        case "sheet.takeoff": return !(!hasNetwork)
        case "cmd.TRENCHMATERIALS": return !(!hasNetwork)
        case "sheet.volumes": return !(document.allSurfaces.count < 2)
        case "reports.volumes-and-materials.compute-materials": return !(document.project.corridors.isEmpty)
        case "reports.design.alignment-report": return !(!hasAlignment)
        case "reports.design.parcel-report": return !(!document.project.sites.contains { !$0.parcels.isEmpty })
        case "cmd.UNISOLATEOBJECTS": return !(viewState.hiddenRefs.isEmpty)
        case "app.exportIFC": return !(document.project.pipeNetworks.isEmpty && document.project.hardscapes.isEmpty)
        default: return true
        }
    }

    /// A button's title, for the few that change with the drawing.
    func itemTitle(_ id: String, _ title: String) -> String {
        switch id {
        case "cmd.UNISOLATEOBJECTS": return viewState.hiddenRefs.isEmpty ? "End Isolation" : "End Isolation (\(viewState.hiddenRefs.count))"
        default: return title
        }
    }

    /// Whether a button carries the surface context menu.
    func itemHasSurfaceMenu(_ id: String) -> Bool {
        switch id {
        case "sheet.createSurface": return true
        default: return false
        }
    }

    /// The view of a catalog control.
    func controlView(_ id: String) -> AnyView {
        switch id {
        case "ctl.design.surfaces.no-surfaces":
            return AnyView(
                Menu { ForEach(document.project.surfaces) { s in Button(s.name) { commands.addToSurface(s.id, items: commands.definitionFromSelection()) } }; if document.project.surfaces.isEmpty { Text("No surfaces") } } label: { Label("Add Selection to Surface", systemImage: "plus.square.on.square") }
                .menuStyle(.borderlessButton).font(.caption).disabled(commands.definitionFromSelection().isEmpty).fixedSize()
            )
        case "ctl.design.surfaces.no-surfaces-2":
            return AnyView(
                Menu { ForEach(document.project.surfaces.filter(\.isRebuildable)) { s in Button(s.name) { commands.rebuildSurface(s.id) } }; if document.project.surfaces.isEmpty { Text("No surfaces") } } label: { Label("Rebuild", systemImage: "arrow.clockwise") }
                .menuStyle(.borderlessButton).font(.caption).fixedSize()
            )
        case "ctl.cad.layers.set-current-layer":
            return AnyView(
                Picker("", selection: Binding(get: { document.project.currentLayer }, set: { v in document.mutate("Set Current Layer") { $0.currentLayer = v } })) {
                    ForEach(document.project.layers.filter { !$0.isFrozen }) { l in
                        HStack { RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: CodeColors.aci(l.color))).frame(width: 10, height: 10); Text(l.name) }.tag(l.name)
                    }
                }.labelsHidden().frame(width: 150)
            )
        case "ctl.cad.drafting.ortho-f8": return AnyView(Toggle("Ortho (F8)", isOn: Binding(get: { document.engine.orthoMode }, set: { document.engine.orthoMode = $0 })).toggleStyle(.checkbox).font(.caption))
        case "ctl.cad.drafting.object-snap-f3": return AnyView(Toggle("Object snap (F3)", isOn: Binding(get: { document.engine.osnapEnabled }, set: { document.engine.osnapEnabled = $0 })).toggleStyle(.checkbox).font(.caption))
        case "ctl.cad.drafting.dynamic-input-f12": return AnyView(Toggle("Dynamic input (F12)", isOn: Binding(get: { document.engine.dynamicInput }, set: { document.engine.dynamicInput = $0 })).toggleStyle(.checkbox).font(.caption))
        case "ctl.insert.location.map":
            return AnyView(
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Map", selection: Binding(get: { MapSource(rawValue: document.project.backgroundMap) ?? .none }, set: { commands.setBackgroundMap($0) })) {
                        ForEach(MapSource.allCases) { Text($0.rawValue).tag($0) }
                    }.frame(width: 190)
                    Text(document.project.geoLocation?.summary ?? "No location set").font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 190, alignment: .leading)
                }
            )
        case "ctl.view.display.points": return AnyView(Toggle("Points", isOn: $viewState.showPoints).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.point-labels": return AnyView(Toggle("Point labels", isOn: $viewState.showPointLabels).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.contours": return AnyView(Toggle("Contours", isOn: $viewState.showContours).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.tin-edges": return AnyView(Toggle("TIN edges", isOn: $viewState.showTinEdges).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.station-labels": return AnyView(Toggle("Station labels", isOn: $viewState.showAlignmentStations).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.corridors": return AnyView(Toggle("Corridors", isOn: $viewState.showCorridors).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.parcels": return AnyView(Toggle("Parcels", isOn: $viewState.showParcels).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.superlines-grading": return AnyView(Toggle("Superlines / grading", isOn: $viewState.showFeatureLines).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.pipe-networks": return AnyView(Toggle("Pipe networks", isOn: $viewState.showPipeNetworks).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.display.crop-boxes": return AnyView(Toggle("Crop boxes", isOn: $viewState.showCropBoxes).toggleStyle(.checkbox).font(.caption)
            .help("Show the point cloud crop boxes' outlines in the plan and 3D views. Hidden, they still crop (CROPBOXDISPLAY)"))
        case "ctl.view.model-viewports.map":
            return AnyView(
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ModelLayout.allCases) { layout in
                        Button { viewState.modelLayout = layout } label: {
                            HStack(spacing: 5) {
                                Image(systemName: layout == .plan ? "map" : (layout == .model ? "cube" : "rectangle.split.2x1")).font(.system(size: 11)).frame(width: 14)
                                Text(layout.rawValue).font(.system(size: 11))
                            }
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .frame(minWidth: 78, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 4).fill(viewState.modelLayout == layout ? Color.accentColor.opacity(0.25) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show the \(layout.rawValue.lowercased()) view")
                    }
                }
            )
        case "ctl.view.model-viewports.shaded-surfaces": return AnyView(Toggle("Shaded surfaces", isOn: $viewState.shadeSurfaces3D).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.model-viewports.wireframe": return AnyView(Toggle("Wireframe", isOn: $viewState.wireframe3D).toggleStyle(.checkbox).font(.caption))
        case "ctl.view.model-viewports.orthographic": return AnyView(Toggle("Orthographic 3D", isOn: $viewState.orthographic3D).toggleStyle(.checkbox).font(.caption)
            .help("Draw the 3D view without perspective: everything the size it is, parallel lines parallel (PERSPECTIVE 0)"))
        case "ctl.view.model-viewports.x":
            return AnyView(
                VStack(alignment: .leading) {
                    Text("3D exaggeration \(viewState.exaggeration3D, specifier: "%.1f")×").font(.caption)
                    Slider(value: $viewState.exaggeration3D, in: 1...10, step: 0.5).frame(width: 120)
                }
            )
        case "ctl.view.navigation.trackpad-scroll":
            return AnyView(
                VStack(alignment: .leading, spacing: 4) {
                    Text("Trackpad scroll").font(.caption)
                    Picker("", selection: Binding(get: { ThemeStore.shared.scrollWheel }, set: { ThemeStore.shared.scrollWheel = $0 })) {
                        ForEach(ScrollWheelAction.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 130)
                        .help("What a two-finger scroll does; the mouse wheel zooms, ⌘-scroll does the other, middle-drag pans, pinch zooms")
                }
            )
        case "ctl.view.background-map.map":
            return AnyView(
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Map", selection: Binding(get: { MapSource(rawValue: document.project.backgroundMap) ?? .none }, set: { commands.setBackgroundMap($0) })) {
                        ForEach(MapSource.allCases) { Text($0.rawValue).tag($0) }
                    }.frame(width: 190)
                    HStack { Text("Opacity").font(.caption); Slider(value: Binding(get: { document.project.mapOpacity }, set: { commands.setMapOpacity($0) }), in: 0.1...1).frame(width: 110) }
                }
            )
        case "ctl.view.appearance.theme":
            return AnyView(
                Picker("Theme", selection: Binding(get: { ThemeStore.shared.appearance }, set: { ThemeStore.shared.appearance = $0 })) {
                    ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 200).font(.caption)
            )
        case "ctl.view.appearance.model-space":
            return AnyView(
                Picker("Model space", selection: Binding(get: { ThemeStore.shared.modelBackground }, set: { ThemeStore.shared.modelBackground = $0 })) {
                    ForEach(ModelBackground.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 200).font(.caption)
            )
        case "ctl.view.profile-view.show-profile-view":
            return AnyView(
                VStack(alignment: .leading) {
                    Toggle("Show profile view", isOn: $viewState.showProfileView).toggleStyle(.checkbox).font(.caption)
                    Text("Exaggeration \(viewState.profileExaggeration, specifier: "%.0f")×").font(.caption)
                    Slider(value: $viewState.profileExaggeration, in: 1...50, step: 1).frame(width: 140)
                }
            )
        case "ctl.output.add-to-sheet": return AnyView(AddToSheetMenu(document: document, grab: nil, label: "Add View to Sheet").font(.system(size: 11)))
        default: return AnyView(EmptyView())
        }
    }
}

import SwiftUI
import AppKit
import Observation

struct ContentView: View {
    @Binding var newCanvasRequest: UUID?
    @State private var showsNewCanvasSheet = false
    @State private var showsResizeCanvasSheet = false
    @State private var imageAdjustmentTitle: String?
    @State private var requestedResizeDimensions: (width: Int, height: Int)?
    @State private var requestedDimensions: (width: Int, height: Int)?
    @State private var oversizedPaste: NSBitmapImageRep?
    @State private var pendingReplacement: (() -> Void)?
    @State private var documentController = ImageDocumentController()
    @State private var openedDocument: ImageDocument?
    @State private var editableImage: EditableImage?
    @State private var rememberedSaveDestination: URL?
    @StateObject private var colorsWindow = ColorsWindowController()
    @State private var primaryColor = PaintColor(red: 0, green: 0, blue: 0)
    @State private var secondaryColor = PaintColor(red: 1, green: 1, blue: 1)
    @State private var brushSettings = BrushSettings(size: 12, opacity: 1, hardness: 1)
    @State private var shapeSettings = ShapeSettings()
    @State private var lineSettings = LineSettings()
    @State private var textSettings = TextSettings()
    @State private var gradientSettings = GradientSettings()
    @State private var canvasTool: CanvasTool = .selection
    @State private var canvasSelection: Selection?
    @State private var selectAllRequest = 0
    @State private var documentError: (title: String, message: String)?
    @State private var layerToRename: UUID?
    @State private var layerPropertiesID: UUID?
    @State private var layerNameDraft = ""
    @State private var canvasViewport = CanvasViewport(
        canvasWidth: 1,
        canvasHeight: 1,
        imageWidth: 1,
        imageHeight: 1
    )

    private var editorWorkspace: some View {
        VStack(spacing: 0) {

            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        openImage()
                    } label: {
                        Label("Open Image", systemImage: "folder")
                    }
                    .accessibilityLabel("Open Image")

                    Button {
                        _ = savePNG(isSaveAs: true)
                    } label: {
                        Label("Save As PNG", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityLabel("Save As PNG")
                    .disabled(editableImage == nil)

                }
                .buttonStyle(.borderless)

                if let document = openedDocument {
                    Divider().frame(height: 18)
                    Text((document.sourceURL ?? rememberedSaveDestination)?.lastPathComponent ?? "Untitled")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                HStack(spacing: 4) {
                    Button {
                        canvasViewport.zoomOut(around: canvasViewport.canvasCenter)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .frame(width: 26, height: 24)
                    }
                    .accessibilityLabel("Zoom Out")
                    .disabled(openedDocument == nil)

                    Text("\(Int((canvasViewport.zoomScale * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(minWidth: 42)
                        .accessibilityLabel("Zoom level")

                    Button {
                        canvasViewport.zoomIn(around: canvasViewport.canvasCenter)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .frame(width: 26, height: 24)
                    }
                    .accessibilityLabel("Zoom In")
                    .disabled(openedDocument == nil)

                    Button("100%") {
                        canvasViewport.set100Percent(around: canvasViewport.canvasCenter)
                    }
                    .disabled(openedDocument == nil)

                    Button("Fit") {
                        canvasViewport.fitToWindow()
                    }
                    .disabled(openedDocument == nil)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))
            HStack(spacing: 8) {
                Text("Tool:")
                Image(systemName: activeToolSymbol)
                    .accessibilityHidden(true)
                Text(activeToolName)
                    .accessibilityValue(activeToolName)
                    .accessibilityIdentifier("active-tool-name")
                BrushToolbar(settings: $brushSettings)
                    .opacity((canvasTool == .paintbrush || canvasTool == .eraser) ? 1 : 0)
                    .allowsHitTesting(canvasTool == .paintbrush || canvasTool == .eraser)
                    .accessibilityHidden(canvasTool != .paintbrush && canvasTool != .eraser)
                if canvasTool == .shape { ShapeToolbar(settings: $shapeSettings) }
                if canvasTool == .line {
                    LineToolbar(settings: $lineSettings)
                }
                if canvasTool == .text {
                    TextToolbar(settings: $textSettings, primaryColor: primaryColor)
                }
                if canvasTool == .gradient { GradientToolbar(settings: $gradientSettings) }
            }
            .font(.caption)
            .padding(.leading, 14)
            Divider()
                .zIndex(1)

            HStack(spacing: 0) {
                leftSidebar
                Divider()
                ImageCanvas(
                    document: openedDocument,
                    editableImage: editableImage,
                    tool: canvasTool,
                    brushSettings: brushSettings,
                    shapeSettings: shapeSettings,
                    lineSettings: lineSettings,
                    textSettings: textSettings,
                    gradientSettings: gradientSettings,
                    primaryColor: primaryColor,
                    secondaryColor: secondaryColor,
                    viewport: canvasViewport,
                    selectAllRequest: selectAllRequest,
                    onSelectionChange: { canvasSelection = $0 },
                    onColorPick: { color, secondary in
                        if secondary { secondaryColor = color } else { primaryColor = color }
                    }
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .zIndex(0)

                Divider()
                VStack(spacing: 0) {
                    layersPanel
                    Divider()
                    historyPanel
                }
                .frame(width: 220, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, minHeight: 600)
    }

    private var workspaceWithSheets: some View {
        editorWorkspace
        .sheet(isPresented: $showsNewCanvasSheet, onDismiss: createRequestedCanvas) {
            NewCanvasSheet { width, height in requestedDimensions = (width, height) }
        }
        .sheet(isPresented: $showsResizeCanvasSheet, onDismiss: resizeRequestedCanvas) {
            resizeCanvasSheet
        }
        .sheet(isPresented: Binding(get: { imageAdjustmentTitle != nil }, set: { if !$0 { imageAdjustmentTitle = nil } })) {
            if let editableImage, let title = imageAdjustmentTitle {
                if title == "Curves" {
                    CurveAdjustmentSheet(editableImage: editableImage) { values in
                        guard let output = ImageAdjustmentProcessor.applyCurve(editableImage.bitmap, values: values) else {
                            return
                        }
                        _ = editableImage.applyRasterAdjustment(output, title: "Curves")
                    }
                    .frame(width: 520, height: 620)
                } else {
                    ImageAdjustmentSheet(editableImage: editableImage, title: title) { values, posterizeValues, levelsValues in
                        if title == "Posterize" {
                            guard let output = ImageAdjustmentProcessor.posterize(editableImage.bitmap,
                                                                                  values: posterizeValues) else { return }
                            _ = editableImage.applyRasterAdjustment(output, title: "Posterize")
                        } else if title == "Levels" {
                            guard let output = ImageAdjustmentProcessor.adjustedBitmap(from: editableImage.bitmap,
                                                                                       levels: levelsValues) else { return }
                            _ = editableImage.applyRasterAdjustment(output, title: "Levels")
                        } else {
                            _ = editableImage.applyAdjustments(values, title: title)
                        }
                    }
                    .frame(width: title == "Levels" ? 680 : 560,
                           height: title == "Levels" ? 480 : title == "Posterize" ? 600 : 620)
                }
            }
        }
        .sheet(
            isPresented: Binding(
                get: { layerPropertiesID != nil },
                set: { if !$0 { layerPropertiesID = nil } }
            )
        ) {
            if let editableImage,
               let layerPropertiesID,
               editableImage.layers.contains(where: { $0.id == layerPropertiesID }) {
                LayerPropertiesSheet(editableImage: editableImage, layerID: layerPropertiesID)
                    .frame(width: 320)
            }
        }
        .alert(
            "Save changes before replacing this image?",
            isPresented: Binding(
                get: { pendingReplacement != nil },
                set: { if !$0 { pendingReplacement = nil } }
            ),
            presenting: pendingReplacement
        ) { replace in
            Button("Save") {
                // Let the confirmation dismiss before a save panel or write error takes focus.
                Task { @MainActor in
                    if OpenImageReplacementPolicy.shouldReplace(
                        hasUnsavedChanges: true, choice: .save, saveOutcome: savePNG()
                    ) { replace() }
                }
            }
            Button("Discard", role: .destructive) { replace() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your edits to this image have not been saved.")
        }
        .alert(
            "The pasted image is larger than the canvas.",
            isPresented: Binding(get: { oversizedPaste != nil }, set: { if !$0 { oversizedPaste = nil } }),
            presenting: oversizedPaste
        ) { pixels in
            Button("Expand Canvas") { startPaste(pixels, expandingCanvas: true) }
            Button("Keep Canvas Size") { startPaste(pixels) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Expand the canvas to fit the image, or keep its size and position the part you want to paste.")
        }
        .alert(
            documentError?.title ?? "",
            isPresented: Binding(
                get: { documentError != nil },
                set: { isPresented in
                    if !isPresented {
                        documentError = nil
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(documentError?.message ?? "")
        }
    }

    private var workspaceWithDialogs: some View {
        workspaceWithSheets
        .alert(
            "Rename Layer",
            isPresented: Binding(
                get: { layerToRename != nil },
                set: { isPresented in
                    if !isPresented { layerToRename = nil }
                }
            )
        ) {
            TextField("Layer Name", text: $layerNameDraft)
            Button("Cancel", role: .cancel) { layerToRename = nil }
            Button("Rename") {
                if let layerToRename {
                    _ = editableImage?.renameLayer(id: layerToRename, to: layerNameDraft)
                }
                layerToRename = nil
            }
        } message: {
            Text("Enter a name for this layer.")
        }
    }

    var body: some View {
        let _ = editableImage?.revision
        workspaceWithDialogs
        .onAppear { colorsWindow.configure(primary: $primaryColor, secondary: $secondaryColor) }
        .onDisappear { colorsWindow.close() }
        .focusedSceneValue(\.colorsVisibility, $colorsWindow.isVisible)
        .focusedSceneValue(\.newCanvasAction, { showsNewCanvasSheet = true })
        .focusedSceneValue(\.resizeCanvasAction, resizeCanvasAction)
        .focusedSceneValue(\.imageAdjustmentAction, { imageAdjustmentTitle = $0 })
        .focusedSceneValue(\.layerPropertiesAction, {
            if let editableImage { layerPropertiesID = editableImage.activeLayerID }
        })
        .focusedSceneValue(\.pixelMoveEditableImage, showsNewCanvasSheet || showsResizeCanvasSheet ? nil : editableImage)
        .focusedSceneValue(\.canvasToolBinding, showsNewCanvasSheet || showsResizeCanvasSheet ? nil : $canvasTool)
        .focusedSceneValue(\.saveAction, { savePNG() })
        .focusedSceneValue(\.saveAsAction, { savePNG(isSaveAs: true) })
        .focusedSceneValue(
            \.clipboardEditingActions,
            showsNewCanvasSheet || showsResizeCanvasSheet || layerToRename != nil || layerPropertiesID != nil ? nil : ClipboardEditingActions(
                copy: { copySelectionToClipboard() },
                cut: { cutSelectionToClipboard() },
                delete: { deleteSelection() },
                paste: { pasteFromClipboard() },
                selectAll: { selectEntireImage() },
                canCopy: editableImage?.canCopyPixels(in: canvasSelection) == true,
                canCut: editableImage?.canCutPixels(in: canvasSelection) == true,
                canSelectAll: editableImage != nil && canvasTool != .movePixels
            )
        )
        .task {
            guard openedDocument == nil else { return }
#if DEBUG
            if let path = ProcessInfo.processInfo.environment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"], !path.isEmpty {
                openImage(at: URL(fileURLWithPath: path))
                return
            }
#endif
            createBlankCanvas(width: ImageDocument.defaultWidth, height: ImageDocument.defaultHeight)
            if newCanvasRequest != nil {
                newCanvasRequest = nil
                showsNewCanvasSheet = true
            }
        }
        .background {
            UnsavedChangesExitGuard(
                hasUnsavedChanges: { editableImage?.requiresSaveConfirmation == true },
                requestWindowClose: { requestExit(.windowClose) },
                requestApplicationQuit: { requestExit(.applicationQuit) }
            )
            .frame(width: 0, height: 0)
        }
    }

    @ViewBuilder private var resizeCanvasSheet: some View {
        if let editableImage {
            ResizeCanvasSheet(width: editableImage.bitmap.pixelsWide, height: editableImage.bitmap.pixelsHigh) {
                width, height in requestedResizeDimensions = (width, height)
            }
        }
    }

    private var resizeCanvasAction: (() -> Void)? {
        guard editableImage != nil, !showsNewCanvasSheet, !showsResizeCanvasSheet else { return nil }
        return { showsResizeCanvasSheet = true }
    }

    /// Keeps canvas modes together and separates the immediate crop action from them.
    private var toolPalette: some View {
        VStack(spacing: 2) {
            Text("Tools")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            toolButton("Select", symbol: "rectangle.dashed", tool: .selection)
                .help("Rectangle Select (S)")
            toolButton("Ellipse Select", symbol: "circle.dashed", tool: .ellipseSelection)
                .help("Ellipse Select")
            toolButton("Lasso Select", symbol: "lasso", tool: .lassoSelection)
                .help("Lasso Select")
            toolButton("Paintbrush", symbol: "paintbrush", tool: .paintbrush)
                .help("Paintbrush")
            toolButton("Pencil", symbol: "pencil", tool: .pencil)
                .help("Pencil (P)")
            toolButton("Shape", symbol: "square.on.circle", tool: .shape)
                .help("Shape (O)")
            toolButton("Line", symbol: "line.diagonal", tool: .line)
                .help("Line (L). Drag the center handle to curve, Return to apply, Escape to cancel.")
            toolButton("Gradient", symbol: "paintpalette", tool: .gradient)
                .help("Gradient (G)")
            toolButton("Text", symbol: "textformat", tool: .text)
                .help("Text (T). Click to type; click elsewhere to commit; Escape to cancel.")
            toolButton("Eraser", symbol: "eraser", tool: .eraser)
                .help("Eraser (E)")
            toolButton("Fill Bucket", symbol: "drop.fill", tool: .fillBucket)
                .help("Fill Bucket")
            toolButton("Magic Wand", symbol: "wand.and.stars", tool: .magicWand)
                .help("Magic Wand")
            toolButton("Color Picker", symbol: "eyedropper", tool: .colorPicker)
                .help("Color Picker (I)")
            toolButton("Pan", symbol: "hand.draw", tool: .pan)
                .help("Pan (H)")
            toolButton("Move Pixels", symbol: "arrow.up.and.down.and.arrow.left.and.right", tool: .movePixels)
                .disabled(editableImage?.supportsPixelMovement != true)
                .help("Move Selected Pixels (M)")

            Divider().padding(.vertical, 3)

            Button {
                guard let editableImage, let canvasSelection else { return }
                _ = editableImage.crop(to: canvasSelection)
            } label: {
                paletteIcon("crop")
            }
            .accessibilityLabel("Crop to Selection")
            .help("Crop to Selection")
            .disabled(editableImage?.canCrop(to: canvasSelection) != true)
        }
        .buttonStyle(.plain)
        .padding(8)
        .frame(width: 58)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    /// Keeps the tool column compact while colors live in a floating window.
    private var leftSidebar: some View {
        toolPalette
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    /// Identifies the current tool in the top toolbar.
    private var activeToolName: String {
        switch canvasTool {
        case .selection: "Select"
        case .ellipseSelection: "Ellipse Select"
        case .lassoSelection: "Lasso Select"
        case .eraser: "Eraser"
        case .paintbrush: "Paintbrush"
        case .pencil: "Pencil"
        case .shape: "Shape"
        case .line: "Line"
        case .text: "Text"
        case .gradient: "Gradient"
        case .fillBucket: "Fill Bucket"
        case .magicWand: "Magic Wand"
        case .colorPicker: "Color Picker"
        case .movePixels: "Move Pixels"
        case .pan: "Pan"
        }
    }

    private var activeToolSymbol: String {
        switch canvasTool {
        case .selection: "rectangle.dashed"
        case .ellipseSelection: "circle.dashed"
        case .lassoSelection: "lasso"
        case .eraser: "eraser"
        case .paintbrush: "paintbrush"
        case .pencil: "pencil"
        case .shape: "square.on.circle"
        case .line: "line.diagonal"
        case .text: "textformat"
        case .gradient: "paintpalette"
        case .fillBucket: "drop.fill"
        case .magicWand: "wand.and.stars"
        case .colorPicker: "eyedropper"
        case .movePixels: "arrow.up.and.down.and.arrow.left.and.right"
        case .pan: "hand.draw"
        }
    }

    /// Uses the same selection binding as menu shortcuts and paste.
    private func toolButton(_ title: String, symbol: String, tool: CanvasTool) -> some View {
        let selected = canvasTool == tool
        return Button {
            canvasTool = tool
        } label: {
            paletteIcon(symbol)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.accentColor.opacity(0.18))
                            .strokeBorder(Color.accentColor, lineWidth: 1)
                    }
                }
        }
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }

    /// Gives every palette action the same icon size and click target.
    private func paletteIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .frame(width: 32, height: 28)
            .contentShape(Rectangle())
    }

    private var layersPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("Layers")
                    .font(.headline)
                Spacer()
                Button {
                    guard let editableImage else { return }
                    _ = editableImage.addLayer(name: "Layer \(editableImage.layers.count + 1)")
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Layer")
                .disabled(editableImage == nil)

                Button {
                    guard let editableImage else { return }
                    _ = editableImage.deleteLayer(id: editableImage.activeLayerID)
                } label: {
                    Image(systemName: "minus")
                }
                .accessibilityLabel("Delete Active Layer")
                .disabled(editableImage.map { $0.layers.count <= 1 } ?? true)
            }

            if let editableImage {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(editableImage.layers.enumerated()).reversed(), id: \.element.id) { item in
                            layerRow(
                                item.element,
                                stackIndex: item.offset,
                                in: editableImage
                            )
                        }
                    }
                }
            } else {
                Text("Open an image to add layers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        }
        .padding(12)
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("History")
                .font(.headline)
            if let editableImage {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(editableImage.historyEntries) { entry in
                            Button {
                                _ = editableImage.selectHistoryEntry(id: entry.id)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: entry.symbol)
                                        .frame(width: 18)
                                        .accessibilityLabel("History action icon")
                                        .accessibilityIdentifier("history-icon-\(entry.id)")
                                    Text(entry.title)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if entry.isCurrent { Image(systemName: "checkmark") }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                                .background(entry.isCurrent ? Color.accentColor.opacity(0.16) : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("History: \(entry.title)")
                            .accessibilityIdentifier("history-entry-\(entry.id)")
                            .accessibilityValue(entry.isCurrent ? "Current" : "Not current")
                        }
                    }
                }
            } else {
                Text("Open an image to view its history.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
    }

    private func layerRow(_ layer: EditableLayer, stackIndex: Int, in editableImage: EditableImage) -> some View {
        HStack(spacing: 5) {
            Button {
                _ = editableImage.setLayerVisibility(id: layer.id, isVisible: !layer.isVisible)
            } label: {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                    .frame(width: 18)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")

            Button {
                _ = editableImage.setActiveLayer(id: layer.id)
            } label: {
                Text(layer.name)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Select \(layer.name)")
            .accessibilityIdentifier("layer-select-\(layer.id.uuidString)")
            .contextMenu {
                Button("Flip Horizontal") {
                    _ = editableImage.flipLayer(id: layer.id, horizontally: true)
                }
                Button("Flip Vertical") {
                    _ = editableImage.flipLayer(id: layer.id, horizontally: false)
                }
                Button("Properties…") {
                    layerPropertiesID = layer.id
                }
                Button("Rename") {
                    layerNameDraft = layer.name
                    layerToRename = layer.id
                }
            }

            Button {
                _ = editableImage.moveLayer(id: layer.id, toIndex: stackIndex + 1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Move \(layer.name) Up")
            .disabled(stackIndex >= editableImage.layers.count - 1)

            Button {
                _ = editableImage.moveLayer(id: layer.id, toIndex: stackIndex - 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Move \(layer.name) Down")
            .disabled(stackIndex <= 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(editableImage.activeLayerID == layer.id
                    ? Color.accentColor.opacity(0.16)
                    : Color.clear)
        }
        .contentShape(Rectangle())
    }

    private func savePNG(isSaveAs: Bool = false) -> OpenImageReplacementPolicy.SaveOutcome {
        guard let editableImage else {
            return .failed
        }

        let action = SaveDestinationPolicy.action(
            isSaveAs: isSaveAs,
            rememberedDestination: rememberedSaveDestination
        )
        let destination: URL
        switch action {
        case .presentSaveAs:
            let nameURL = openedDocument?.sourceURL ?? rememberedSaveDestination
            let baseName = nameURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
            guard let selectedURL = ImageFilePicker.choosePNGSaveURL(defaultName: "\(baseName).png") else {
                return .cancelled
            }
            destination = selectedURL
        case let .writeTo(rememberedURL):
            destination = rememberedURL
        }

        editableImage.finishPendingLine()
        guard let data = ImageExporter.pngData(from: editableImage) else {
            documentError = ("Unable to Save PNG", "The current image state could not be encoded as PNG.")
            return .failed
        }

        do {
            try data.write(to: destination, options: .atomic)
            rememberedSaveDestination = SaveDestinationPolicy.destinationAfterWrite(
                to: destination,
                outcome: .succeeded,
                previousDestination: rememberedSaveDestination
            )
            editableImage.markSaved()
            return .succeeded
        } catch {
            rememberedSaveDestination = SaveDestinationPolicy.destinationAfterWrite(
                to: destination,
                outcome: .failed,
                previousDestination: rememberedSaveDestination
            )
            documentError = ("Unable to Save PNG", error.localizedDescription)
            return .failed
        }
    }

    private func copySelectionToClipboard() -> Bool {
        guard let editableImage,
              let canvasSelection,
              let snapshot = editableImage.copyPixels(in: canvasSelection) else {
            return false
        }
        return ImageClipboard.write(snapshot)
    }

    private func cutSelectionToClipboard() -> Bool {
        guard let editableImage,
              let selection = selectionAfterSettlingFloatingMove(in: editableImage),
              let snapshot = editableImage.copyPixels(in: selection),
              ImageClipboard.write(snapshot) else {
            return false
        }
        return editableImage.cutPixels(in: selection) != nil
    }

    /// Deletes selected pixels without changing the system pasteboard.
    private func deleteSelection() -> Bool {
        guard let editableImage,
              let selection = selectionAfterSettlingFloatingMove(in: editableImage) else { return false }
        return editableImage.deletePixels(in: selection)
    }

    /// Commits a moved region before cut/delete so the selected destination pixels enter history first.
    private func selectionAfterSettlingFloatingMove(in editableImage: EditableImage) -> Selection? {
        guard let selection = canvasSelection else { return nil }
        guard editableImage.floatingPixelMove != nil else { return selection }
        let previousRestoreVersion = editableImage.selectionRestoreVersion
        guard editableImage.commitFloatingPixelMove() else { return nil }
        return editableImage.selectionRestoreVersion == previousRestoreVersion
            ? selection
            : editableImage.selectionAfterHistoryAction
    }

    /// Settles any floating edit before replacing its outline with the full canvas.
    private func selectEntireImage() {
        guard canvasTool != .movePixels, let editableImage,
              !(editableImage.floatingPixelMove != nil && editableImage.floatingPixelPaste != nil) else { return }
        if editableImage.floatingPixelMove != nil, !editableImage.commitFloatingPixelMove() { return }
        if editableImage.floatingPixelPaste != nil, !editableImage.commitFloatingPixelPaste() { return }
        selectAllRequest += 1
    }

    /// Retains the clipboard snapshot until the user chooses how to place an oversized image.
    private func pasteFromClipboard() {
        guard let editableImage, editableImage.floatingPixelMove == nil,
              editableImage.floatingPixelPaste == nil, let pixels = ImageClipboard.read() else { return }
        if pixels.pixelsWide > editableImage.bitmap.pixelsWide || pixels.pixelsHigh > editableImage.bitmap.pixelsHigh {
            oversizedPaste = pixels
        } else {
            startPaste(pixels)
        }
    }

    private func startPaste(_ pixels: NSBitmapImageRep, expandingCanvas: Bool = false) {
        guard let editableImage else { return }
        guard let session = editableImage.beginPixelPaste(pixels, expandingCanvas: expandingCanvas) else {
            documentError = ("Unable to Paste", "The bitmap could not be created at this size.")
            return
        }
        editableImage.setFloatingPixelPaste(session)
        if editableImage.supportsPixelMovement { canvasTool = .movePixels }
    }

    /// Handles Create once the dimensions sheet has closed so replacement prompts can take focus.
    private func createRequestedCanvas() {
        guard let dimensions = requestedDimensions else { return }
        requestedDimensions = nil
        createBlankCanvas(width: dimensions.width, height: dimensions.height)
    }

    /// Applies the requested dimensions after the sheet dismisses.
    private func resizeRequestedCanvas() {
        guard let dimensions = requestedResizeDimensions else { return }
        requestedResizeDimensions = nil
        guard let editableImage,
              dimensions.width != editableImage.bitmap.pixelsWide || dimensions.height != editableImage.bitmap.pixelsHigh else {
            return
        }
        guard editableImage.resizeCanvas(width: dimensions.width, height: dimensions.height) else {
            documentError = ("Unable to Resize Canvas", "The canvas could not be resized to those dimensions.")
            return
        }
        canvasSelection = nil
    }

    /// Prepares the complete editable document before requesting permission to replace the current one.
    private func createBlankCanvas(width: Int, height: Int) {
        guard let document = ImageDocument.blank(width: width, height: height),
              let image = EditableImage(document: document) else {
            documentError = ("Unable to Create Canvas", "The bitmap could not be created at this size.")
            return
        }
        requestReplacement { install(document: document, editableImage: image) }
    }

    private func openImage() {
        // Select the candidate first so canceling the picker never prompts or mutates state.
        guard let url = ImageFilePicker.chooseImageURL() else { return }
        requestReplacement { openImage(at: url) }
    }

    private func openImage(at url: URL) {
        do {
            let document = try ImageLoader.load(from: url)
            guard let newEditableImage = EditableImage(document: document) else {
                print("Failed to create an editable copy of the selected image")
                return
            }

            // Replace the document only after loading and editable-copy creation succeed.
            install(document: document, editableImage: newEditableImage)
        } catch {
            print("Failed to open image: \(error)")
        }
    }

    private func install(document: ImageDocument, editableImage: EditableImage) {
        documentController.open(document)
        openedDocument = document
        self.editableImage = editableImage
        canvasSelection = nil
        rememberedSaveDestination = SaveDestinationPolicy.destinationAfterOpeningNewImage()
        canvasTool = .selection
        canvasViewport.updateImageSize(
            width: document.pixelSize.width,
            height: document.pixelSize.height
        )
        canvasViewport.fitToWindow()
    }

    /// Runs immediately for a clean document or retains the action while the user decides.
    private func requestReplacement(_ replace: @escaping () -> Void) {
        if editableImage?.requiresSaveConfirmation == true {
            pendingReplacement = replace
        } else {
            replace()
        }
    }

    private enum ExitRequest {
        case windowClose
        case applicationQuit
    }

    private func requestExit(_ exitRequest: ExitRequest) -> Bool {
        let hasUnsavedChanges = editableImage?.requiresSaveConfirmation == true
        guard hasUnsavedChanges else {
            switch exitRequest {
            case .windowClose:
                return UnsavedChangesExitPolicy.shouldCloseWindow(
                    hasUnsavedChanges: false,
                    choice: nil
                )
            case .applicationQuit:
                return UnsavedChangesExitPolicy.shouldQuitApplication(
                    hasUnsavedChanges: false,
                    choice: nil
                )
            }
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        switch exitRequest {
        case .windowClose:
            alert.messageText = "Save changes before closing this window?"
        case .applicationQuit:
            alert.messageText = "Save changes before quitting ImageEditor?"
        }
        alert.informativeText = "Your edits to this image have not been saved."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")

        let choice: OpenImageReplacementPolicy.Choice
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            choice = .save
        case .alertSecondButtonReturn:
            choice = .discard
        default:
            choice = .cancel
        }

        let saveOutcome = choice == .save ? savePNG() : nil
        switch exitRequest {
        case .windowClose:
            return UnsavedChangesExitPolicy.shouldCloseWindow(
                hasUnsavedChanges: true,
                choice: choice,
                saveOutcome: saveOutcome
            )
        case .applicationQuit:
            return UnsavedChangesExitPolicy.shouldQuitApplication(
                hasUnsavedChanges: true,
                choice: choice,
                saveOutcome: saveOutcome
            )
        }
    }
}

private struct ImageAdjustmentSheet: View {
    let editableImage: EditableImage
    let title: String
    let apply: (ImageAdjustmentValues, PosterizeValues, LevelsAdjustmentValues) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values = ImageAdjustmentValues()
    @State private var posterizeValues = PosterizeValues()
    @State private var levelsValues = LevelsAdjustmentValues()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title == "Levels" ? "Levels Adjustment" : title)
                .font(.title2.weight(.semibold))
            if title != "Levels", let preview = previewImage {
                Image(nsImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: title == "Levels" ? 150 : 300)
                    .background(Color.secondary.opacity(0.15))
                    .accessibilityIdentifier("adjustment-preview")
            }
            if title == "Brightness/Contrast" {
                adjustmentSlider("Brightness", value: $values.brightness, range: -1...1,
                                 id: "adjustment-brightness", neutralValue: 0, step: 0.01, decimals: 2)
                adjustmentSlider("Contrast", value: $values.contrast, range: -1...1,
                                 id: "adjustment-contrast", neutralValue: 0, step: 0.01, decimals: 2)
            } else if title == "Hue/Saturation" {
                adjustmentSlider("Hue", value: Binding(get: { values.hue * 360 }, set: { values.hue = $0 / 360 }),
                                 range: -180...180, id: "adjustment-hue", neutralValue: 0)
                adjustmentSlider("Saturation", value: Binding(get: { values.saturation * 100 }, set: { values.saturation = $0 / 100 }),
                                 range: 0...200, id: "adjustment-saturation", neutralValue: 100)
                adjustmentSlider("Lightness", value: Binding(get: { values.lightness * 100 }, set: { values.lightness = $0 / 100 }),
                                 range: -100...100, id: "adjustment-lightness", neutralValue: 0)
            } else if title == "Levels" {
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 4) {
                        Text("Input Histogram").font(.caption.weight(.semibold))
                        LevelsHistogram(bitmap: editableImage.bitmap, channels: levelsValues.channels)
                    }
                    .frame(width: 145)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("levels-input-histogram")

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Input").font(.caption.weight(.semibold))
                        levelSlider("Black", value: Binding(get: { levelsValues.inputBlack * 255 }, set: { levelsValues.inputBlack = $0 / 255 }),
                                    range: 0...max(0, levelsValues.inputWhite * 255 - 1), id: "levels-input-black")
                        levelSlider("Gamma", value: $levelsValues.gamma, range: 0.1...10,
                                    id: "levels-gamma", step: 0.01, decimals: 2)
                        levelSlider("White", value: Binding(get: { levelsValues.inputWhite * 255 }, set: { levelsValues.inputWhite = $0 / 255 }),
                                    range: min(255, levelsValues.inputBlack * 255 + 1)...255, id: "levels-input-white")
                    }
                    .frame(width: 148)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("levels-input-controls")

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Output").font(.caption.weight(.semibold))
                        levelSlider("Black", value: Binding(get: { levelsValues.outputBlack * 255 }, set: { levelsValues.outputBlack = $0 / 255 }),
                                    range: 0...max(0, levelsValues.outputWhite * 255 - 1), id: "levels-output-black")
                        levelSlider("White", value: Binding(get: { levelsValues.outputWhite * 255 }, set: { levelsValues.outputWhite = $0 / 255 }),
                                    range: min(255, levelsValues.outputBlack * 255 + 1)...255, id: "levels-output-white")
                    }
                    .frame(width: 125)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("levels-output-controls")

                    VStack(spacing: 4) {
                        Text("Output Histogram").font(.caption.weight(.semibold))
                        LevelsHistogram(bitmap: editableImage.bitmap, channels: levelsValues.channels,
                                        adjustment: levelsValues)
                    }
                    .frame(width: 145)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("levels-output-histogram")
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: 14) {
                    ForEach(LevelsChannel.allCases, id: \.self) { channel in
                        Toggle(channel.title, isOn: Binding(
                            get: { levelsValues.channels.contains(channel) },
                            set: { isEnabled in
                                if isEnabled { levelsValues.channels.insert(channel) }
                                else { levelsValues.channels.remove(channel) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("levels-channel-\(channel.identifier)")
                    }
                }
            } else if title == "Posterize" {
                ForEach(PosterizeChannel.allCases, id: \.self) { channel in
                    adjustmentSlider(channel.title,
                                     value: Binding(get: { Double(posterizeValues.levels(for: channel)) },
                                                    set: { posterizeValues.setLevels(Int($0.rounded()), for: channel) }),
                                     range: 2...32, id: "posterize-\(channel.identifier)", neutralValue: 16)
                }
                Toggle("Linked", isOn: Binding(
                    get: { posterizeValues.isLinked },
                    set: { isLinked in
                        var updated = posterizeValues
                        updated.isLinked = isLinked
                        if isLinked { updated.setLevels(updated.redLevels, for: .red) }
                        posterizeValues = updated
                    }
                ))
                .accessibilityIdentifier("posterize-linked")
            }
            Spacer(minLength: 0)
            HStack {
                if title == "Levels" {
                    Button("Auto") {
                        if let automatic = ImageAdjustmentProcessor.autoLevels(
                            for: editableImage.bitmap, preserving: levelsValues
                        ) { levelsValues = automatic }
                    }
                    .accessibilityIdentifier("levels-auto")
                }
                Button("Reset") {
                    values = ImageAdjustmentValues()
                    posterizeValues = PosterizeValues()
                    levelsValues = LevelsAdjustmentValues()
                }
                .accessibilityIdentifier("adjustment-reset")
                Spacer()
                if title == "Levels" {
                    adjustmentActionButtons
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("adjustment-cancel")
                    adjustmentApplyButton
                }
            }
        }
        .padding(20)
    }

    private var previewImage: NSImage? {
        if title == "Posterize" {
            return editableImage.adjustmentPreviewImage { bitmap in
                ImageAdjustmentProcessor.posterize(bitmap, values: posterizeValues)
            }
        }
        if title == "Levels" {
            return editableImage.adjustmentPreviewImage { bitmap in
                ImageAdjustmentProcessor.adjustedBitmap(from: bitmap, levels: levelsValues)
            }
        }
        return editableImage.adjustmentPreviewImage(values)
    }

    @ViewBuilder
    private var adjustmentActionButtons: some View {
        adjustmentApplyButton
        Button("Cancel", role: .cancel) { dismiss() }
            .accessibilityIdentifier("adjustment-cancel")
    }

    private var adjustmentApplyButton: some View {
        Button("OK") { apply(values, posterizeValues, levelsValues); dismiss() }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("adjustment-apply")
            .disabled(title == "Levels" ? levelsValues.isIdentity :
                title == "Posterize" ? false : values.isIdentity)
    }

    private func levelSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                             id: String, step: Double = 1, decimals: Int = 0) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer(minLength: 2)
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(decimals))))
                    .font(.caption.monospacedDigit())
                    .accessibilityIdentifier("\(id)-value")
            }
            Slider(value: value, in: range)
                .accessibilityLabel("\(title) Level")
                .accessibilityIdentifier(id)
            HStack(spacing: 3) {
                Button("−") { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) }
                    .accessibilityLabel("Decrease \(title)")
                Button("+") { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) }
                    .accessibilityLabel("Increase \(title)")
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }

    private func adjustmentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                                  id: String, neutralValue: Double, step: Double = 1, decimals: Int = 0) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
            HStack(spacing: 8) {
                Slider(value: value, in: range)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier(id)
                    .accessibilityValue(value.wrappedValue.formatted(.number.precision(.fractionLength(decimals))))
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(decimals))))
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
                    .accessibilityIdentifier("\(id)-value")
                Button("−") { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) }
                    .accessibilityLabel("Decrease \(title)")
                Button("+") { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) }
                    .accessibilityLabel("Increase \(title)")
                Button("↶") { value.wrappedValue = neutralValue }
                    .accessibilityLabel("Reset \(title)")
            }
        }
    }
}

private extension PosterizeChannel {
    var title: String {
        switch self { case .red: "Red"; case .green: "Green"; case .blue: "Blue" }
    }
    var identifier: String {
        switch self { case .red: "red"; case .green: "green"; case .blue: "blue" }
    }
}

private extension LevelsChannel {
    var title: String {
        switch self { case .red: "R"; case .green: "G"; case .blue: "B" }
    }
    var identifier: String {
        switch self { case .red: "red"; case .green: "green"; case .blue: "blue" }
    }
}

private struct LevelsHistogram: View {
    let bitmap: NSBitmapImageRep
    let channels: Set<LevelsChannel>
    let adjustment: LevelsAdjustmentValues?
    @State private var histograms: [LevelsChannel: [Int]]

    init(bitmap: NSBitmapImageRep, channels: Set<LevelsChannel>, adjustment: LevelsAdjustmentValues? = nil) {
        self.bitmap = bitmap
        self.channels = channels
        self.adjustment = adjustment
        _histograms = State(initialValue: Self.histogramBins(for: bitmap))
    }

    var body: some View {
        Canvas { context, size in
            let displayHistograms = adjustment.map { transformedHistograms(histograms, using: $0) } ?? histograms
            let maximum = max(1, displayHistograms.values.flatMap { $0 }.max() ?? 1)
            for channel in LevelsChannel.allCases where channels.contains(channel) {
                guard let bins = displayHistograms[channel] else { continue }
                var path = Path()
                for (index, count) in bins.enumerated() {
                    let x = CGFloat(index) / CGFloat(max(1, bins.count - 1)) * size.width
                    let y = size.height - CGFloat(count) / CGFloat(maximum) * size.height
                    if index == 0 { path.move(to: CGPoint(x: x, y: size.height)) }
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                let color: Color = channel == .red ? .red : channel == .green ? .green : .blue
                context.fill(path, with: .color(color.opacity(0.28)))
                context.stroke(path, with: .color(color.opacity(0.85)), lineWidth: 1)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(Rectangle().stroke(Color.secondary.opacity(0.6), lineWidth: 1))
    }

    private func transformedHistograms(_ source: [LevelsChannel: [Int]],
                                       using adjustment: LevelsAdjustmentValues) -> [LevelsChannel: [Int]] {
        var result = Dictionary(uniqueKeysWithValues: LevelsChannel.allCases.map { ($0, [Int](repeating: 0, count: 64)) })
        for channel in LevelsChannel.allCases {
            guard let bins = source[channel] else { continue }
            for (index, count) in bins.enumerated() where count > 0 {
                let input = Double(index) / Double(max(1, bins.count - 1))
                let output: Double
                if adjustment.channels.contains(channel) {
                    let normalized = min(1, max(0, (input - adjustment.inputBlack) /
                                                   (adjustment.inputWhite - adjustment.inputBlack)))
                    output = adjustment.outputBlack + pow(normalized, 1 / adjustment.gamma) *
                        (adjustment.outputWhite - adjustment.outputBlack)
                } else {
                    output = input
                }
                let outputIndex = min(63, max(0, Int((output * 63).rounded())))
                result[channel]?[outputIndex] += count
            }
        }
        return result
    }

    private static func histogramBins(for bitmap: NSBitmapImageRep) -> [LevelsChannel: [Int]] {
        var result = Dictionary(uniqueKeysWithValues: LevelsChannel.allCases.map { ($0, [Int](repeating: 0, count: 64)) })
        let pixelCount = bitmap.pixelsWide * bitmap.pixelsHigh
        let stride = max(1, Int(sqrt(Double(pixelCount) / 100_000)))
        for y in Swift.stride(from: 0, to: bitmap.pixelsHigh, by: stride) {
            for x in Swift.stride(from: 0, to: bitmap.pixelsWide, by: stride) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0 else { continue }
                result[.red]?[min(63, Int(color.redComponent * 64))] += 1
                result[.green]?[min(63, Int(color.greenComponent * 64))] += 1
                result[.blue]?[min(63, Int(color.blueComponent * 64))] += 1
            }
        }
        return result
    }
}

private struct CurveAdjustmentSheet: View {
    let editableImage: EditableImage
    let apply: (CurveAdjustmentValues) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var values = CurveAdjustmentValues()
    @State private var activePointID: UUID?
    @State private var dragStartPoint: CurvePoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Curves")
                .font(.title2.weight(.semibold))

            HStack {
                Text("Transfer Map")
                Picker("Transfer Map", selection: $values.transferMap) {
                    ForEach(CurveTransferMap.allCases, id: \.self) { transferMap in
                        Text(transferMap.rawValue).tag(transferMap)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("curve-transfer-map")
                Spacer()
                if let point = selectedPoint {
                    Text("(\(Int((point.x * 255).rounded())), \(Int((point.y * 255).rounded())))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if let preview = editableImage.adjustmentPreviewImage(transform: {
                ImageAdjustmentProcessor.applyCurve($0, values: values)
            }) {
                Image(nsImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 170)
                    .background(Color.secondary.opacity(0.15))
                    .accessibilityIdentifier("adjustment-preview")
            }

            curveEditor
                .frame(height: 300)

            HStack {
                Button("Add Control Point", action: addControlPoint)
                    .accessibilityIdentifier("curve-add-control-point")
                Spacer()
                Button("Reset") { values = CurveAdjustmentValues() }
                    .accessibilityIdentifier("curve-reset")
            }

            Text("Tip: Right-click a control point to remove it.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .accessibilityIdentifier("curve-cancel")
                Spacer()
                Button("Apply") { apply(values); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("curve-apply")
                    .disabled(values.isIdentity)
            }
        }
        .padding(20)
    }

    private var curveEditor: some View {
        GeometryReader { geometry in
            ZStack {
                Canvas { context, size in
                    var grid = Path()
                    for index in 0...4 {
                        let fraction = CGFloat(index) / 4
                        let x = size.width * fraction
                        let y = size.height * fraction
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    var curve = Path()
                    for (index, point) in values.points.enumerated() {
                        let position = CGPoint(x: CGFloat(point.x) * size.width,
                                               y: CGFloat(1 - point.y) * size.height)
                        if index == 0 { curve.move(to: position) } else { curve.addLine(to: position) }
                    }
                    context.stroke(curve, with: .color(.primary), lineWidth: 2)
                    context.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(.primary.opacity(0.8)), lineWidth: 1)
                }

                ForEach(values.points) { point in
                    let index = values.points.firstIndex(of: point) ?? 0
                    Button {} label: {
                        Circle()
                            .fill(Color.primary)
                            .frame(width: index == 0 || index == values.points.count - 1 ? 10 : 14,
                                   height: index == 0 || index == values.points.count - 1 ? 10 : 14)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .position(x: CGFloat(point.x) * geometry.size.width,
                              y: CGFloat(1 - point.y) * geometry.size.height)
                    .accessibilityLabel("Curve Control Point \(index + 1)")
                    .accessibilityIdentifier("curve-control-point-\(point.id.uuidString)")
                    .contextMenu {
                        if index > 0 && index < values.points.count - 1 {
                            Button("Remove Control Point", role: .destructive) {
                                values.points.remove(at: index)
                            }
                        }
                    }
                }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .local)
                    .onChanged { gesture in
                        if activePointID == nil {
                            activePointID = nearestInteriorPoint(to: gesture.startLocation, in: geometry.size)?.id
                        }
                        guard let activePointID else { return }
                        moveControlPoint(activePointID, to: gesture.location, in: geometry.size)
                    }
                    .onEnded { _ in activePointID = nil }
            )
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("curve-editor")
    }

    private var selectedPoint: CurvePoint? {
        values.points.dropFirst().dropLast().first
    }

    private func addControlPoint() {
        let pair = zip(values.points, values.points.dropFirst()).max { lhs, rhs in
            lhs.1.x - lhs.0.x < rhs.1.x - rhs.0.x
        }
        guard let pair else { return }
        let x = (pair.0.x + pair.1.x) / 2
        values.points.append(CurvePoint(x: x, y: x))
        values.points.sort { $0.x < $1.x }
    }

    private func nearestInteriorPoint(to location: CGPoint, in size: CGSize) -> CurvePoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        return values.points.dropFirst().dropLast().min { lhs, rhs in
            curvePointDistance(lhs, to: location, in: size) < curvePointDistance(rhs, to: location, in: size)
        }.flatMap { point in
            curvePointDistance(point, to: location, in: size) <= 28 ? point : nil
        }
    }

    private func curvePointDistance(_ point: CurvePoint, to location: CGPoint, in size: CGSize) -> CGFloat {
        hypot(CGFloat(point.x) * size.width - location.x,
              CGFloat(1 - point.y) * size.height - location.y)
    }

    private func moveControlPoint(_ pointID: UUID, to location: CGPoint, in size: CGSize) {
        guard let index = values.points.firstIndex(where: { $0.id == pointID }),
              index > 0, index < values.points.count - 1,
              size.width > 0, size.height > 0 else { return }
        var point = values.points[index]
        let minimumX = values.points[index - 1].x + 0.001
        let maximumX = values.points[index + 1].x - 0.001
        point.x = min(max(Double(location.x / size.width), minimumX), maximumX)
        point.y = min(max(1 - Double(location.y / size.height), 0), 1)
        var updatedValues = values
        updatedValues.points[index] = point
        values = updatedValues
    }
}

/// Controls font family and image-pixel size for new canvas text.
private struct TextToolbar: View {
    @Binding var settings: TextSettings
    let primaryColor: PaintColor

    private var fontNames: [String] { RasterText.availableFontFamilies }

    var body: some View {
        HStack(spacing: 10) {
            Picker("Font", selection: $settings.fontName) {
                ForEach(fontNames, id: \.self) { name in Text(name).tag(name) }
            }
            .labelsHidden()
            .accessibilityLabel("Text Font")
            .accessibilityIdentifier("text-font-picker")
            .frame(width: 150)

            Toggle(isOn: $settings.isBold) {
                Image(systemName: "bold")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
                .toggleStyle(.button)
                .controlSize(.large)
                .accessibilityLabel("Bold")
                .accessibilityIdentifier("text-bold-toggle")
            Toggle(isOn: $settings.isItalic) {
                Image(systemName: "italic")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
                .toggleStyle(.button)
                .controlSize(.large)
                .accessibilityLabel("Italic")
                .accessibilityIdentifier("text-italic-toggle")
            Toggle(isOn: $settings.isUnderlined) {
                Image(systemName: "underline")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
                .toggleStyle(.button)
                .controlSize(.large)
                .accessibilityLabel("Underline")
                .accessibilityIdentifier("text-underline-toggle")

            Text("Size")
                .foregroundStyle(.secondary)
            Stepper(value: $settings.fontSize, in: 1...512, step: 1) {
                Text("\(Int(settings.fontSize.rounded())) px")
                    .monospacedDigit()
                    .frame(width: 58, alignment: .leading)
            }
            .accessibilityLabel("Text Size")
            .accessibilityIdentifier("text-font-size")

            Text("Color")
                .foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(nsColor: primaryColor.nsColor))
                .frame(width: 18, height: 18)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary.opacity(0.6), lineWidth: 1))
                .accessibilityLabel("Primary text color")
                .help("Text uses the current primary color from Colors.")
        }
        .buttonStyle(.borderless)
    }
}

private struct GradientToolbar: View {
    @Binding var settings: GradientSettings

    var body: some View {
        Picker("Gradient Type", selection: $settings.kind) {
            ForEach(GradientKind.allCases) { kind in Text(kind.rawValue).tag(kind) }
        }
        .labelsHidden()
        .accessibilityLabel("Gradient Type")
        .accessibilityIdentifier("gradient-type-picker")
        .frame(width: 165)

        Picker("Gradient Mode", selection: $settings.mode) {
            ForEach(GradientMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
        }
        .labelsHidden()
        .accessibilityLabel("Gradient Mode")
        .accessibilityIdentifier("gradient-mode-picker")
        .frame(width: 120)
    }
}

/// Edits compositing properties for one layer without selecting it for pixel operations.
private struct LayerPropertiesSheet: View {
    @Environment(\.dismiss) private var dismiss

    let editableImage: EditableImage
    let layerID: UUID
    @State private var opacityPreview: LayerOpacityPreview

    init(editableImage: EditableImage, layerID: UUID) {
        self.editableImage = editableImage
        self.layerID = layerID
        let opacity = editableImage.layers.first(where: { $0.id == layerID })?.opacity ?? 1
        _opacityPreview = State(initialValue: LayerOpacityPreview(
            editableImage: editableImage,
            layerID: layerID,
            opacity: opacity
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let layer = editableImage.layers.first(where: { $0.id == layerID }) {
                Text(layer.name)
                    .font(.headline)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Opacity")
                        Spacer()
                        LayerOpacityValueLabel(value: opacityPreview.percentageLabel)
                    }
                    Slider(
                        value: Binding(
                            get: { opacityPreview.opacity },
                            set: { opacityPreview.update(to: $0) }
                        ),
                        in: 0...1,
                        onEditingChanged: { isEditing in
                            if isEditing {
                                editableImage.beginLayerOpacityAdjustment(id: layerID)
                            } else {
                                opacityPreview.flush()
                                editableImage.finishLayerOpacityAdjustment()
                            }
                        }
                    )
                    .accessibilityLabel("Layer Opacity")
                    .accessibilityIdentifier("layer-opacity-slider")
                }

                HStack {
                    Spacer()
                    Button("Done") {
                        finishAdjustment()
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear(perform: finishAdjustment)
    }

    private func finishAdjustment() {
        opacityPreview.flush()
        editableImage.finishLayerOpacityAdjustment()
    }
}

/// Exposes the current percentage as native static text for VoiceOver and UI automation.
private struct LayerOpacityValueLabel: NSViewRepresentable {
    let value: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.textColor = .secondaryLabelColor
        field.alignment = .right
        field.setAccessibilityIdentifier("layer-opacity-value")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.stringValue = value
        field.setAccessibilityLabel(value)
    }
}

/// Applies the latest slider value at a bounded rate, while updating the percentage immediately.
@MainActor
@Observable
private final class LayerOpacityPreview {
    let editableImage: EditableImage
    let layerID: UUID
    var opacity: Double
    var percentageLabel: String { "\(Int((opacity * 100).rounded()))%" }

    @ObservationIgnored private var applyTask: Task<Void, Never>?

    init(editableImage: EditableImage, layerID: UUID, opacity: Double) {
        self.editableImage = editableImage
        self.layerID = layerID
        self.opacity = opacity
    }

    func update(to value: Double) {
        opacity = value
        guard applyTask == nil else { return }
        applyTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 50_000_000)
            } catch {
                return
            }
            guard let self else { return }
            applyTask = nil
            _ = editableImage.setLayerOpacity(id: layerID, opacity: opacity)
        }
    }

    func flush() {
        applyTask?.cancel()
        applyTask = nil
        _ = editableImage.setLayerOpacity(id: layerID, opacity: opacity)
    }
}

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
                ImageAdjustmentSheet(editableImage: editableImage, title: title) { values in
                    _ = editableImage.applyAdjustments(values, title: title)
                }
                .frame(width: 520, height: 560)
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
    let apply: (ImageAdjustmentValues) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values = ImageAdjustmentValues()
    @State private var selectedTonalRange = "Shadows"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.weight(.semibold))
            if let preview = editableImage.adjustmentPreviewImage(values) {
                Image(nsImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 300)
                    .background(Color.secondary.opacity(0.15))
                    .accessibilityIdentifier("adjustment-preview")
            }
            if title == "Brightness/Contrast" {
                adjustmentSlider("Brightness", value: $values.brightness, range: -1...1, id: "adjustment-brightness")
                adjustmentSlider("Contrast", value: $values.contrast, range: -1...1, id: "adjustment-contrast")
            } else if title == "Hue/Saturation" {
                adjustmentSlider("Hue", value: $values.hue, range: -0.5...0.5, id: "adjustment-hue")
                adjustmentSlider("Saturation", value: $values.saturation, range: 0...2, id: "adjustment-saturation")
            } else if title == "Levels" {
                adjustmentSlider("Black Point", value: $values.blackPoint,
                                 range: 0...max(0, values.whitePoint - 0.001), id: "adjustment-black-point")
                adjustmentSlider("White Point", value: $values.whitePoint,
                                 range: min(1, values.blackPoint + 0.001)...1, id: "adjustment-white-point")
                adjustmentSlider("Gamma", value: $values.gamma, range: 0.1...10, id: "adjustment-gamma")
            } else {
                colorBalanceSliders
            }
            Spacer(minLength: 0)
            HStack {
                Button("Reset") { values = ImageAdjustmentValues() }
                    .accessibilityIdentifier("adjustment-reset")
                Button("Cancel", role: .cancel) { dismiss() }
                    .accessibilityIdentifier("adjustment-cancel")
                Spacer()
                Button("Apply") { apply(values); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("adjustment-apply")
                    .disabled(values.isIdentity)
            }
        }
        .padding(20)
    }

    private var colorBalanceSliders: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Adjust the color balance for one tonal range at a time.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(["Shadows", "Midtones", "Highlights"], id: \.self) { range in
                    Button {
                        selectedTonalRange = range
                    } label: {
                        Text(range)
                            .font(.callout.weight(selectedTonalRange == range ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                if selectedTonalRange == range {
                                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.2))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(range)
                }
            }
            .padding(3)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("adjustment-color-balance-tones")

            switch selectedTonalRange {
            case "Shadows":
                colorBalanceGroup("Shadows", red: $values.shadowRed, green: $values.shadowGreen,
                                  blue: $values.shadowBlue, prefix: "adjustment-shadows")
            case "Midtones":
                colorBalanceGroup("Midtones", red: $values.midtoneRed, green: $values.midtoneGreen,
                                  blue: $values.midtoneBlue, prefix: "adjustment-midtones")
            default:
                colorBalanceGroup("Highlights", red: $values.highlightRed, green: $values.highlightGreen,
                                  blue: $values.highlightBlue, prefix: "adjustment-highlights")
            }
        }
    }

    private func colorBalanceGroup(_ title: String, red: Binding<Double>, green: Binding<Double>,
                                   blue: Binding<Double>, prefix: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            colorBalanceChannel("Red", value: red, id: "\(prefix)-red")
            colorBalanceChannel("Green", value: green, id: "\(prefix)-green")
            colorBalanceChannel("Blue", value: blue, id: "\(prefix)-blue")
            Text("− shifts toward less of the channel · + shifts toward more")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func colorBalanceChannel(_ title: String, value: Binding<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(2))))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: -1...1)
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
    }

    private func adjustmentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text(value.wrappedValue.formatted(.number.precision(.fractionLength(2)))).monospacedDigit() }
            Slider(value: value, in: range).accessibilityLabel(title).accessibilityIdentifier(id)
        }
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

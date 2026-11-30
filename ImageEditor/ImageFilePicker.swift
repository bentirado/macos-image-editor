import AppKit
import UniformTypeIdentifiers

enum ImageFilePicker {
    
    static func chooseImageURL() -> URL? {
        let panel = NSOpenPanel()
        
        panel.title = "Open Image"
        panel.prompt = "Open"
        panel.allowedContentTypes = [.image]
        panel.allowsOtherFileTypes = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        
        guard panel.runModal() == .OK else {
            return nil
        }
        
        return panel.url
    }

    /// Presents a native save panel restricted to PNG output.
    static func choosePNGSaveURL(defaultName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save Image As"
        panel.prompt = "Save"
        panel.allowedContentTypes = [.png]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = defaultName

        guard panel.runModal() == .OK else {
            return nil
        }

        return panel.url
    }
}

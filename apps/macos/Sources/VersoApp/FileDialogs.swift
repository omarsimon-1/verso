import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VersoCore

@MainActor
enum VersoFileDialogs {
    static func pickMediaToAttach(completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Attach Photos or Videos"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .movie, .audiovisualContent, .heic, .heif]
        if let win = NSApp.keyWindow {
            panel.beginSheetModal(for: win) { response in
                if response == .OK {
                    completion(panel.urls)
                }
            }
        } else if panel.runModal() == .OK {
            completion(panel.urls)
        }
    }

    static func pickFolder(title: String, prompt: String, completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let win = NSApp.keyWindow {
            panel.beginSheetModal(for: win) { response in
                if response == .OK, let url = panel.url {
                    completion(url)
                }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            completion(url)
        }
    }
}

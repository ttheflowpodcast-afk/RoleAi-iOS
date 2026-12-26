import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers

enum ImportKind: String, Identifiable {
    case archive, xvc, folder, reference, recording
    var id: String { rawValue }
}

// Import a local copy from the provider. Only the legacy folder option
// needs open-in-place access to a security-scoped directory.
struct ImportPicker: UIViewControllerRepresentable {
    let kind: ImportKind
    let xvc: XVCCopySession
    let close: () -> Void
    let complete: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType]
        switch kind {
        case .archive, .xvc: types = [.zip, .archive]
        case .folder: types = [.folder]
        case .reference, .recording:
            types = [.audio, .wav, .mp3, .mpeg4Audio, .aiff, .movie, .data]
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: kind != .folder)
        picker.allowsMultipleSelection = kind == .xvc || kind == .reference || kind == .recording
        if kind == .xvc {
            xvc.attach(picker, close: close, completion: complete)
        } else {
            picker.delegate = context.coordinator
        }
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: ([URL]) -> Void
        init(_ complete: @escaping ([URL]) -> Void) { self.complete = complete }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete([]) }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls)
        }
    }
}

// Held by the root view, not by the transient sheet. UIDocumentPicker's
// delegate is weak and a large multi-file copy may outlive that sheet.
@MainActor
final class XVCCopySession: NSObject, ObservableObject, UIDocumentPickerDelegate {
    @Published private(set) var waiting = false
    private var controller: UIDocumentPickerViewController?
    private var transfer = XVCTransfer()
    private var emptySelection = false
    private var close: (() -> Void)?
    private var completion: (([URL]) -> Void)?

    func attach(_ picker: UIDocumentPickerViewController, close: @escaping () -> Void,
                completion: @escaping ([URL]) -> Void) {
        controller = picker
        transfer = XVCTransfer()
        emptySelection = false
        self.close = close
        self.completion = completion
        picker.delegate = self
    }

    func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard picker === controller else { return }
        emptySelection = urls.isEmpty
        receive(urls)
    }

    func documentPickerWasCancelled(_ picker: UIDocumentPickerViewController) {
        guard picker === controller else { return }
        receive([])
    }

    private func receive(_ urls: [URL]) {
        let result = transfer.receive(urls)
        if let result { finish(result) }
        else if !transfer.dismissed { close?() }
    }

    func dismissed() {
        guard controller != nil else { return }
        close = nil
        if let urls = transfer.close() { finish(urls) }
        else { waiting = true }
    }

    func cancelWait() {
        guard waiting else { return }
        finish([])
    }

    private func finish(_ urls: [URL]) {
        let deliver = completion
        controller?.delegate = nil
        controller = nil
        close = nil
        completion = nil
        waiting = false
        if !urls.isEmpty || emptySelection { deliver?(urls) }
    }
}

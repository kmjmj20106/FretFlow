import AppKit
import SwiftUI

// 음원 분리 화면이 붙어 있는 창에서만 재생 단축키를 처리한다.
struct PlaybackKeys: NSViewRepresentable {
    let model: SeparationModel
    let input: URL?
    let track: String?

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.model = model
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        view.model = model
        view.updateSource(input, track: track)
    }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) {
        view.detach()
    }

    final class KeyView: NSView {
        weak var model: SeparationModel?
        private var monitor: Any?
        private var input: URL?
        private var track: String?

        func updateSource(_ input: URL?, track: String?) {
            guard self.input != input || self.track != track else { return }
            self.input = input
            self.track = track
            // 파일이나 악보를 열면 macOS가 주소 또는 BPM 칸을 자동 선택하는 것을 해제한다.
            guard input != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let window = self?.window, window.attachedSheet == nil else { return }
                window.makeFirstResponder(nil)
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, let window = self.window, window === event.window,
                          window.isKeyWindow, window.attachedSheet == nil, NSApp.modalWindow == nil,
                          !self.isHiddenOrHasHiddenAncestor, let model = self.model,
                          model.work == nil, model.duration != nil else { return false }
                    guard let action = Self.action(for: event, responder: window.firstResponder) else { return false }
                    switch action {
                    case .toggle:
                        guard model.canPlay else { return false }
                        if !event.isARepeat { model.togglePlayback() }
                    case .seek(let delta):
                        model.seek(model.playhead + delta)
                    }
                    return true
                }
                return handled ? nil : event
            }
        }

        enum Action: Equatable { case toggle, seek(Double) }

        static func action(for event: NSEvent, responder: NSResponder?) -> Action? {
            guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  !(responder is NSText), !(responder is NSTextField) else { return nil }
            switch event.keyCode {
            case 49: return .toggle
            case 123, 124:
                guard !(responder is NSControl) else { return nil }
                return .seek(event.keyCode == 123 ? -5 : 5)
            default: return nil
            }
        }
    }
}

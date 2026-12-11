import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
@MainActor
struct FretFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    @State private var showGuide = false
    var body: some Scene {
        Window("FretFlow", id: "studio") {
            ContentView(model: model, showGuide: $showGuide)
                .onOpenURL { url in
                    guard url.isFileURL, url.pathExtension.lowercased() == "fretflow" else { return }
                    model.goTo(.separation)
                    model.separation.openProject(url)
                }
                .onAppear {
                    if CommandLine.arguments.contains("--demo") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                            if model.connected, model.page == .studio, model.mode == .demo, !model.isListening {
                                model.toggleListening()
                            }
                        }
                    }
                }
        }
        .defaultSize(width: 1240, height: 900)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .help) {
                Button("FretFlow 사용 가이드") { showGuide = true }
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                Button("프로젝트 열기…") {
                    model.goTo(.separation)
                    model.separation.chooseProject()
                }.keyboardShortcut("o")
                Button("프로젝트 저장…") { model.separation.saveProject() }
                    .keyboardShortcut("s")
                    .disabled(model.page != .separation || model.separation.input == nil || model.separation.work != nil)
            }
            CommandMenu("연습") {
                Button("시작 / 일시정지") { model.toggleListening() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(model.page != .studio && model.page != .tuner)
                Button("코드 기록 지우기") { model.clearHistory() }
                Divider()
                Button("연습 스튜디오") { model.goTo(.studio) }.keyboardShortcut("1", modifiers: [.command])
                Button("코드 라이브러리") { model.goTo(.library) }.keyboardShortcut("2", modifiers: [.command])
                Button("음원 분리") { model.goTo(.separation) }.keyboardShortcut("3", modifiers: [.command])
                Button("기타 튜너") { model.goTo(.tuner) }.keyboardShortcut("4", modifiers: [.command])
            }
        }
    }
}

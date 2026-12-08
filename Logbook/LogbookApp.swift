import AppKit
import AVFoundation
import Combine
import SwiftUI
import UserNotifications

@main
struct LogbookApp: App {
    @StateObject private var navigationAvailability = NavigationAvailability()

    init() {
        // Logbook uses independent windows. AppKit otherwise adds tab commands to View.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    private let startup = Result { () throws -> LogbookStore in
        let bundleID = Bundle.main.bundleIdentifier ?? "com.example.logbook"
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appending(path: bundleID, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Clear reminders scheduled by the previous notification-based rest timer.
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["strength-rest-complete"])
        let alarm = Bundle.main.url(forResource: "RestAlarm", withExtension: "wav").flatMap {
            try? AVAudioPlayer(contentsOf: $0)
        }
        alarm?.numberOfLoops = -1
        return try LogbookStore(url: directory.appending(path: "Logbook.store")) { ringing in
            if ringing {
                alarm?.play()
            } else {
                alarm?.stop()
                alarm?.currentTime = 0
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch startup {
                case .success(let store):
                    RootView(resumeStrengthRest: store.library.activeStrengthSession?.restDeadline != nil)
                        .environment(store)
                case .failure(let error):
                    ContentUnavailableView(
                        "Couldn’t Open Logbook", systemImage: "externaldrive.badge.exclamationmark",
                        description: Text(error.localizedDescription)
                    )
                }
            }
            .scrollIndicators(.never, axes: .vertical)
            .frame(minWidth: 680, minHeight: 440)
        }
        .commands {
            SidebarCommands()
            NavigationCommands(availability: navigationAvailability)
        }
    }
}

struct WindowNavigation {
    let selection: Destination?
    let isLocked: Bool
    let select: @MainActor (Destination?) -> Void
}

extension FocusedValues {
    private struct WindowNavigationKey: FocusedValueKey {
        typealias Value = WindowNavigation
    }

    private struct CashFlowSearchActionKey: FocusedValueKey {
        typealias Value = @MainActor () -> Void
    }

    var windowNavigation: WindowNavigation? {
        get { self[WindowNavigationKey.self] }
        set { self[WindowNavigationKey.self] = newValue }
    }

    var cashFlowSearchAction: (@MainActor () -> Void)? {
        get { self[CashFlowSearchActionKey.self] }
        set { self[CashFlowSearchActionKey.self] = newValue }
    }
}

private struct NavigationCommands: Commands {
    @FocusedValue(\.windowNavigation) private var navigation
    @FocusedValue(\.cashFlowSearchAction) private var searchCashFlow
    @ObservedObject var availability: NavigationAvailability

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            page("Settings…", destination: .settings, key: ",")
        }

        CommandGroup(after: .pasteboard) {
            Button("Search Transactions") { searchCashFlow?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(searchCashFlow == nil || !availability.canNavigate)
        }

        CommandGroup(before: .sidebar) {
            page("Home", destination: nil, key: "0")
            page(Destination.checkIns.sidebarTitle, destination: .checkIns, key: "1")
            page(Destination.strengthTraining.sidebarTitle, destination: .strengthTraining, key: "2")
            page(Destination.accountBalances.sidebarTitle, destination: .accountBalances, key: "3")
            page(Destination.monthlyCashFlow.sidebarTitle, destination: .monthlyCashFlow, key: "4")
            Divider()
        }
    }

    private var canNavigate: Bool {
        navigation?.isLocked == false && availability.canNavigate
    }

    private func page(_ title: LocalizedStringKey, destination: Destination?, key: KeyEquivalent) -> some View {
        Toggle(title, isOn: Binding(
            get: { navigation.map { $0.selection == destination } ?? false },
            // Selecting a checked item repeats the same action as clicking its sidebar row.
            set: { _ in select(destination) }
        ))
        .keyboardShortcut(key, modifiers: .command)
        .disabled(!canNavigate)
    }

    private func select(_ destination: Destination?) {
        guard canNavigate else { return }
        navigation?.select(destination)
    }
}

@MainActor
private final class NavigationAvailability: ObservableObject {
    private var windowChanges: AnyCancellable?

    init() {
        let notifications = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.willBeginSheetNotification,
            NSWindow.didEndSheetNotification
        ]
        // AppKit can keep the same focused SwiftUI scene while a sheet owns keyboard input.
        windowChanges = Publishers.MergeMany(notifications.map { NotificationCenter.default.publisher(for: $0) })
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var canNavigate: Bool {
        guard let window = NSApp.keyWindow, window === NSApp.mainWindow else { return false }
        return window.attachedSheet == nil && NSApp.modalWindow == nil
    }
}

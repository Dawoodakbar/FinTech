//
//  VaultlyApp.swift
//  Vaultly
//
//  Created by Dawood Akbar on 10/12/2026.
//

import SwiftUI

@main
struct VaultlyApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var appState = AppState(container: .live)

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                // Hide balances in the app switcher snapshot (privacy screen).
                .overlay {
                    if scenePhase != .active {
                        Rectangle().fill(.background).ignoresSafeArea()
                    }
                }
                // App lock timer: note when we leave, check the time when we come back.
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: appState.lock.didEnterBackground()
                    case .active: appState.lock.willEnterForeground()
                    default: break
                    }
                }
        }
    }
}

/// Shows login when signed out, the dashboard when signed in.
struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        switch appState.phase {
        case .launching:
            ProgressView("Loading…")
                .task { await appState.restoreSession() }
        case .signedOut:
            LoginView(auth: appState.container.auth, showDemoHint: appState.container.mode == .mock)
        case .signedIn:
            // While locked, the dashboard isn't even built: balances never sit behind the lock screen.
            if appState.isLocked {
                LockView()
            } else {
                DashboardView(banking: appState.container.banking)
            }
        }
    }
}

#Preview("Root – signed out") {
    RootView().environment(AppState.preview(signedIn: false))
}

#Preview("Root – signed in") {
    RootView().environment(AppState.preview())
}

#Preview("Root – locked") {
    RootView().environment(AppState.preview(locked: true))
}

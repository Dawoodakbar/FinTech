//
//  FinTechApp.swift
//  FinTech
//
//  Created by Dawood Akbar on 10/12/2026.
//

import SwiftUI

@main
struct FinTechApp: App {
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
            DashboardView(banking: appState.container.banking)
        }
    }
}

#Preview("Root – signed out") {
    RootView().environment(AppState.preview(signedIn: false))
}

#Preview("Root – signed in") {
    RootView().environment(AppState.preview())
}

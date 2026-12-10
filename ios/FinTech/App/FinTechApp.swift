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
        if appState.session != nil {
            DashboardView(banking: appState.container.banking)
        } else {
            LoginView(auth: appState.container.auth)
        }
    }
}

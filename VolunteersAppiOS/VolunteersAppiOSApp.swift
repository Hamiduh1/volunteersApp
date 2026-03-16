//
//  VolunteersAppiOSApp.swift
//  VolunteersAppiOS
//
//  Created by HAMIDUH MULINDWA on 3/15/26.
//

import SwiftUI
import FirebaseCore

@main
struct VolunteersAppiOSApp: App {
    init() {
        FirebaseApp.configure()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

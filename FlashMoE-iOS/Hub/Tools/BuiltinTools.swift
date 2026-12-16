/*
 * BuiltinTools.swift — registers the app's agent tools.
 */

import Foundation
import HubKit

@MainActor
enum BuiltinTools {
    static func registerAll(in registry: ToolRegistry, providers: ProviderStore) {
        // Tools are added here as they are built (web, code, images, browser...).
    }
}

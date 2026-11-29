import Foundation
import os

/// Namespace for the shared rendering framework.
///
/// Phase 1 ships only identity, logging and shared settings plumbing.
/// Parsing, sanitizing, templating and web rendering arrive in phase 2.
public enum MarkdownRenderKit {
    /// Framework semantic version (tracks the app's marketing version).
    public static var version: String {
        Bundle(for: BundleToken.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// The framework's own resource bundle (vendored CSS/JS live here from phase 2).
    public static var resourceBundle: Bundle { Bundle(for: BundleToken.self) }

    /// User-visible product name (from `PRODUCT_DISPLAY_NAME` in Config/Base.xcconfig).
    public static var displayName: String {
        Bundle.main.object(forInfoDictionaryKey: "ProofsheetDisplayName") as? String ?? "Proofsheet"
    }

    /// Descriptive name for README/About contexts (from `PRODUCT_DESCRIPTIVE_NAME`).
    public static var descriptiveName: String {
        Bundle.main.object(forInfoDictionaryKey: "ProofsheetDescriptiveName") as? String ?? displayName
    }

    /// Logger scoped to the hosting process's bundle (one subsystem per target).
    public static func logger(category: String) -> Logger {
        Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.ferree.proofsheet", category: category)
    }
}

private final class BundleToken {}

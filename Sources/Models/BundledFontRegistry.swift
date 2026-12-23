import Foundation
import CoreText
import UIKit
import SwiftUI

/// Registers and resolves the bundled open-source plump rounded Simplified Chinese font
/// (`Resource Han Rounded CN`, SIL OFL 1.1) across both SwiftUI chrome and CoreText/TextKit.
public enum BundledFontRegistry {
    public static let roundedMediumPostScriptName = "Resource-Han-Rounded-CN-Medium"
    public static let roundedBoldPostScriptName = "Resource-Han-Rounded-CN-Bold"

    private static let fontResources: [(name: String, ext: String)] = [
        ("ResourceHanRoundedCN-Medium", "ttf"),
        ("ResourceHanRoundedCN-Bold", "ttf")
    ]

    /// Thread-safe one-time registration via Swift static initialization (`dispatch_once`),
    /// caching resolved availability so SwiftUI body evaluations never contend on a lock.
    private static let availability: (medium: Bool, bold: Bool) = {
        for resource in fontResources {
            let url = Bundle.main.url(forResource: resource.name, withExtension: resource.ext)
                ?? Bundle.main.url(forResource: resource.name, withExtension: resource.ext, subdirectory: "Fonts")
            guard let fontURL = url else { continue }
            var cfError: Unmanaged<CFError>?
            _ = CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &cfError)
            _ = cfError?.takeRetainedValue()
        }
        return (
            medium: UIFont(name: roundedMediumPostScriptName, size: 16) != nil,
            bold: UIFont(name: roundedBoldPostScriptName, size: 16) != nil
        )
    }()

    /// Triggers one-time registration eagerly at app launch.
    public static func registerIfNeeded() {
        _ = availability
    }

    public static var isMediumAvailable: Bool { availability.medium }
    public static var isBoldAvailable: Bool { availability.bold }

    public static func uiFont(size: CGFloat, bold: Bool = false) -> UIFont {
        let available = bold ? availability.bold : availability.medium
        let psName = bold ? roundedBoldPostScriptName : roundedMediumPostScriptName
        if available, let custom = UIFont(name: psName, size: size) {
            return custom
        }
        let fallback = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
        if let descriptor = fallback.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: descriptor, size: size)
        }
        return fallback
    }

    public static func swiftUIFont(
        size: CGFloat,
        bold: Bool = false,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        let available = bold ? availability.bold : availability.medium
        let psName = bold ? roundedBoldPostScriptName : roundedMediumPostScriptName
        if available {
            return Font.custom(psName, size: size, relativeTo: textStyle)
        }
        return Font.system(size: size, weight: bold ? .bold : .medium, design: .rounded)
    }

    /// Fixed-size SwiftUI font for reader body parity with TextKit pagination (no Dynamic Type jump).
    public static func swiftUIFixedFont(size: CGFloat, bold: Bool = false) -> Font {
        let available = bold ? availability.bold : availability.medium
        let psName = bold ? roundedBoldPostScriptName : roundedMediumPostScriptName
        if available {
            return Font.custom(psName, fixedSize: size)
        }
        return Font.system(size: size, weight: bold ? .bold : .medium, design: .rounded)
    }
}

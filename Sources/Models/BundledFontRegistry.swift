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

    private static let registrationLock = NSLock()
    private static var hasRegistered = false

    /// Safe to call multiple times from any thread; ensures bundled fonts are registered in process
    /// regardless of whether XcodeGen placed them at bundle root or inside a `Fonts` subdirectory.
    public static func registerIfNeeded() {
        registrationLock.lock()
        if hasRegistered {
            registrationLock.unlock()
            return
        }
        hasRegistered = true
        registrationLock.unlock()

        for resource in fontResources {
            let url = Bundle.main.url(forResource: resource.name, withExtension: resource.ext)
                ?? Bundle.main.url(forResource: resource.name, withExtension: resource.ext, subdirectory: "Fonts")
            guard let fontURL = url else { continue }
            var cfError: Unmanaged<CFError>?
            _ = CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &cfError)
            _ = cfError?.takeRetainedValue()
        }
    }

    public static func uiFont(size: CGFloat, bold: Bool = false) -> UIFont {
        registerIfNeeded()
        let psName = bold ? roundedBoldPostScriptName : roundedMediumPostScriptName
        if let custom = UIFont(name: psName, size: size) {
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
        registerIfNeeded()
        let psName = bold ? roundedBoldPostScriptName : roundedMediumPostScriptName
        if UIFont(name: psName, size: size) != nil {
            return Font.custom(psName, size: size, relativeTo: textStyle)
        }
        return Font.system(size: size, weight: bold ? .bold : .medium, design: .rounded)
    }
}

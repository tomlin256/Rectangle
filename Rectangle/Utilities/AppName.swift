/// AppName.swift

import Foundation

extension Bundle {
    /// The app's name as its Info.plist gives it, for text that is written in the code rather than looked up in a
    /// string table. It is the name of the build that runs: a build that is renamed after compiling shows its own.
    var appName: String {
        guard let name = object(forInfoDictionaryKey: kCFBundleNameKey as String) as? String else {
            fatalError("\(bundlePath) has no \(kCFBundleNameKey as String) in its Info.plist")
        }
        return name
    }
}

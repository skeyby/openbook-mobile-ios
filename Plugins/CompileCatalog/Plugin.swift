import Foundation
import PackagePlugin

/// SwiftPM's command-line build needs the same localized resources Xcode produces.
@main
struct CompileCatalog: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let catalog = context.package.directoryURL.appending(path: "Localization/Localizable.xcstrings")
        let output = context.pluginWorkDirectoryURL
        let files = ["en", "fi", "it"].flatMap { language in
            ["strings", "stringsdict"].map { ext in
                output.appending(path: "\(language).lproj/Localizable.\(ext)")
            }
        }
        return [.buildCommand(
            displayName: "Compile OpenBook translations",
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["xcstringstool", "compile", catalog.path, "-o", output.path],
            inputFiles: [catalog], outputFiles: files
        )]
    }
}

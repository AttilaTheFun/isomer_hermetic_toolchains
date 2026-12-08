import ArgumentParser
import Foundation

/// Android's Dispatch overlay rebuilt with library evolution (sdk/build.sh's
/// dispatch step): the stock SDK's `Dispatch` module is swift-corelibs-
/// libdispatch's Swift overlay (src/swift) built without it, so a library
/// of an app's built resilient warns at `import Dispatch` ("module 'Dispatch'
/// was not compiled with library evolution support"), and a library built
/// for distribution (`-library-level api`) can't import it publicly at all.
/// Apple's SDKs build theirs resilient; this builds the same sources, at the
/// toolchain's release, the same way (CMake's flags: blocks, libdispatch's
/// module map from the SDK, the overlay's shims), adding
/// `-enable-library-evolution` and a `.swiftinterface`.
///
/// The C library beneath (libdispatch.a, libBlocksRuntime.a, the `Dispatch`
/// and `CDispatch` clang modules) stays swift.org's: only the overlay's
/// `Dispatch.swiftmodule` and `libswiftDispatch.a` are replaced, in each
/// `--install` directory, its link name (`swiftDispatch`) as the stock one's.
/// Built before Foundation, which imports Dispatch, so that Foundation is
/// compiled against the module the SDK ships.
struct BuildDispatch: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build-dispatch",
        abstract: "Builds libdispatch's Swift overlay with library evolution and puts it in place of the stock SDK's."
    )

    @OptionGroup var target: TargetOptions

    @Option(help: "A checkout of swift-corelibs-libdispatch at the toolchain's release (its src/swift).")
    var source: String

    @Option(help: "The name a module's files have inside a .swiftmodule directory for this target (aarch64-unknown-linux-android).")
    var moduleTriple: String

    @Option(name: .customLong("install"), help: "A static libraries' directory (<resource-dir>/android) whose Dispatch.swiftmodule and libswiftDispatch.a are replaced. Repeatable.")
    var installDirectories: [String]

    func run() throws {
        let compiler = target.compiler
        let overlay = URL(fileURLWithPath: source).appendingPathComponent("src/swift")
        let sources = try FileManager.default.contentsOfDirectory(atPath: overlay.path)
            .filter { $0.hasSuffix(".swift") }.sorted().map { overlay.appendingPathComponent($0).path }
        guard !sources.isEmpty else { throw CheckFailure("no Swift sources in \(overlay.path)") }

        let out = try makeScratchDirectory("dispatch")
        defer { try? FileManager.default.removeItem(at: out) }
        let module = out.appendingPathComponent("Dispatch.swiftmodule").path
        let interface = out.appendingPathComponent("Dispatch.swiftinterface").path
        let doc = out.appendingPathComponent("Dispatch.swiftdoc").path
        let object = out.appendingPathComponent("Dispatch.o").path
        // One object for the module, no module hash in it (as the SDK's
        // other modules: Package.swift's ISOMER_SWIFT_SDK block).
        let output = try sdk_check.run(compiler.swiftc, compiler.targetArguments + [
            "-swift-version", "5", "-parse-as-library", "-O", "-wmo", "-num-threads", "0",
            "-module-name", "Dispatch", "-module-link-name", "swiftDispatch",
            "-enable-library-evolution",
            // (The .swiftdoc is written beside the module.)
            "-emit-module", "-emit-module-path", module,
            "-emit-module-interface-path", interface,
            "-c", "-o", object,
            "-Xfrontend", "-disable-incremental-llvm-codegen",
            "-Xcc", "-fblocks", "-Xcc", "-I\(overlay.appendingPathComponent("shims").path)",
        ] + sources)
        guard output.status == 0 else {
            throw CheckFailure("the Dispatch overlay didn't compile for \(target.target):\n\(output.stderr)")
        }

        for directory in installDirectories {
            let moduleDirectory = "\(directory)/Dispatch.swiftmodule"
            let archive = "\(directory)/libswiftDispatch.a"
            for existing in [moduleDirectory, archive] where !FileManager.default.fileExists(atPath: existing) {
                throw CheckFailure("the stock SDK has no \(existing) to replace")
            }
            try FileManager.default.removeItem(atPath: moduleDirectory)
            try FileManager.default.createDirectory(atPath: moduleDirectory, withIntermediateDirectories: true)
            for (file, suffix) in [(module, "swiftmodule"), (interface, "swiftinterface"), (doc, "swiftdoc")] {
                try FileManager.default.copyItem(atPath: file, toPath: "\(moduleDirectory)/\(moduleTriple).\(suffix)")
            }
            // llvm-ar's deterministic headers, as the SDK's other archives.
            try FileManager.default.removeItem(atPath: archive)
            _ = try runChecked(compiler.ar, ["crsD", archive, object])
            print("  in: Dispatch.swiftmodule (resilient, with its .swiftinterface), libswiftDispatch.a, in \(directory)")
        }
    }
}

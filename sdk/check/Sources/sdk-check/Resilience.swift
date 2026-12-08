import ArgumentParser
import Foundation

/// Every module a client imports is built with library evolution and ships
/// a `.swiftinterface` that compiles, as an Apple SDK's modules do: a
/// library of an app's built resilient imports it without "module 'M' was
/// not compiled with library evolution support; using it means binary
/// compatibility for 'X' can't be guaranteed" (a warning, which warnings as
/// errors can't raise and nothing can silence; an error in a library built
/// for distribution, at `-library-level api`).
struct Resilience: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Each module, imported publicly by a resilient library, raises no library-evolution diagnostic, and its .swiftinterface typechecks against the SDK."
    )

    @OptionGroup var target: TargetOptions

    @Option(name: .customLong("module"), help: "A Swift module clients import, which must be resilient. Repeatable.")
    var modules: [String]

    func run() throws {
        let compiler = target.compiler
        let scratch = try makeScratchDirectory("resilience")
        defer { try? FileManager.default.removeItem(at: scratch) }
        var problems: [String] = []
        for module in modules {
            // A resilient library importing the module publicly, as a library
            // built for distribution whose interface uses it does.
            let source = scratch.appendingPathComponent("\(module).swift")
            try "public import \(module)\n".write(to: source, atomically: true, encoding: .utf8)
            let typecheck = try sdk_check.run(compiler.swiftc, compiler.targetArguments + [
                "-typecheck", "-swift-version", "5", "-parse-as-library", "-enable-library-evolution",
                "-module-name", "SDKCheckResilient", source.path,
            ])
            if typecheck.status != 0 {
                problems.append("public import \(module) doesn't compile in a resilient library:\n\(typecheck.stderr)")
            } else if typecheck.stderr.contains("not compiled with library evolution support") {
                let lines = typecheck.stderr.split(separator: "\n").filter { $0.contains("library evolution") }
                problems.append("public import \(module): \(lines.first.map(String.init) ?? "not resilient")")
            }

            // Its interface, beside the binary module, typechecked against the
            // SDK as a compiler that can't read the binary one would build it.
            let directory = "\(target.archives)/\(module).swiftmodule"
            let interfaces = ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [])
                .filter { $0.hasSuffix(".swiftinterface") && !$0.hasSuffix(".private.swiftinterface") }
            guard let interface = interfaces.sorted().first else {
                problems.append("\(module).swiftmodule has no .swiftinterface")
                continue
            }
            let verify = try sdk_check.run(compiler.swiftc, ["-frontend", "-typecheck-module-from-interface",
                "\(directory)/\(interface)", "-module-name", module] + compiler.targetArguments)
            if verify.status != 0 {
                problems.append("\(module)'s \(interface) doesn't typecheck:\n\(verify.stderr)")
            }
        }
        print("resilience: \(modules.count) modules")
        try report("resilience", target.target, problems: problems)
    }
}

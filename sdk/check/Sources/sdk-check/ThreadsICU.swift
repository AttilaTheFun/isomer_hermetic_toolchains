import ArgumentParser
import Foundation

/// Builds ICU for the threads SDK's wasm32-unknown-wasip1-threads target
/// (sdk/build.sh wasm-threads-i18n): swift-foundation-icu, the ICU that
/// FoundationInternationalization imports as `_FoundationICU`, from its
/// checkout at the 6.4.2 release (sdk/build.sh's deps step clones and checks
/// it), compiled by the release toolchain's clang against the threads
/// runtime's sysroot (`sdk-check build-threads-runtime`) with its CMake
/// build, as swift.org's build-script builds it for wasm32-unknown-wasip1.
///
/// swift.org's wasm bundle has ICU for wasm32-unknown-wasip1 alone, compiled
/// without atomics or -pthread. wasm-ld takes its objects into a shared
/// memory (they use no atomics or TLS, so none disallows it), but ICU's
/// platform.h turns `U_HAVE_ATOMICS` off on WASI without `_REENTRANT`, and
/// then its locks are nothing: umtx_lock and umtx_unlock are empty
/// functions, its once-initializations plain flags, so two threads that
/// format at once race in ICU's caches. This one is compiled with the
/// threads toolset's flags (`-matomics -mbulk-memory -mthread-model posix
/// -pthread -ftls-model=local-exec`): `U_HAVE_ATOMICS` is on, and its mutexes
/// and once-initializations (umutex) are libc++'s std::mutex and
/// std::condition_variable, which the threads sysroot's libc++ builds on
/// pthreads. Like swift.org's, it is compiled without C++ exceptions (ICU
/// throws none) and carries ICU's data in the archive
/// (icu_packaged_data.cpp's `icudt<N>_dat`), so a program needs no data
/// file.
///
/// In `--out`, laid out as a target's static resources:
///
///   swift_static/wasi/lib_FoundationICU.a
///   swift_static/_foundation_unicode/   ICU's headers and module map
///   ICU-BUILD-INFO.txt                  source, toolchain, flags
///
/// A build whose inputs (the source's commit, the toolchain, the runtime's
/// own inputs, the flags) are those of the one already in `--out` is not
/// repeated.
struct BuildThreadsICU: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build-threads-icu",
        abstract: "Builds swift-foundation-icu (lib_FoundationICU.a and _foundation_unicode/) for wasm32-unknown-wasip1-threads, against the threads runtime's sysroot, with atomics, bulk memory and pthreads."
    )

    @Option(help: "The release toolchain's usr/bin (clang, swiftc, llvm-*, wasm-ld).")
    var bin: String

    @Option(help: "A swift-foundation-icu checkout (sdk/build.sh's deps/swift-foundation-icu, at swift-6.4.2-RELEASE).")
    var source: String

    @Option(help: "The threads runtime's target directory (build-threads-runtime's <out>/wasm32-unknown-wasip1-threads): its WASI.sdk is the sysroot.")
    var runtime: String

    @Option(help: "The build tree.")
    var work: String

    @Option(help: "Where swift_static/ and ICU-BUILD-INFO.txt go.")
    var out: String

    @Option(help: "Parallel jobs (the machine's processors by default).")
    var jobs: Int = ProcessInfo.processInfo.activeProcessorCount

    static let triple = "wasm32-unknown-wasip1-threads"
    /// The threads toolset's C and C++ flags (sdk/build.sh's toolset.json)
    /// but its exceptions: ICU is compiled without them, as swift.org's is.
    static let cxxFlags = ["-matomics", "-mbulk-memory", "-mthread-model", "posix", "-pthread", "-ftls-model=local-exec",
                           "-fno-exceptions", "-D_WASI_EMULATED_SIGNAL", "-D_WASI_EMULATED_MMAN"]

    func run() throws {
        #if !os(Linux)
        throw CheckFailure("build-threads-icu runs on Linux (a container), not on this machine")
        #else
        let fileManager = FileManager.default
        let source = URL(fileURLWithPath: source).standardizedFileURL.path
        let runtime = URL(fileURLWithPath: runtime).standardizedFileURL.path
        let work = URL(fileURLWithPath: work).standardizedFileURL.path
        let out = URL(fileURLWithPath: out).standardizedFileURL.path
        let sysroot = "\(runtime)/WASI.sdk"
        guard fileManager.fileExists(atPath: "\(sysroot)/lib/wasm32-wasip1-threads/libc++.a") else {
            throw CheckFailure("\(runtime) is no threads runtime: no WASI.sdk/lib/wasm32-wasip1-threads/libc++.a")
        }
        guard fileManager.fileExists(atPath: "\(source)/icuSources/CMakeLists.txt") else {
            throw CheckFailure("\(source) is no swift-foundation-icu checkout")
        }

        let commit = try runChecked("/usr/bin/env", ["git", "-C", source, "rev-parse", "HEAD"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let toolchain = try runChecked("\(bin)/swift", ["--version"]).split(separator: "\n").first.map(String.init) ?? ""
        let runtimeInputs = (try? String(contentsOfFile: "\(runtime)/.inputs", encoding: .utf8))
            ?? (try? String(contentsOfFile: "\(runtime)/BUILD-INFO.txt", encoding: .utf8)) ?? ""
        let stamp = ([
            "swift-foundation-icu \(commit)",
            "toolchain: \(toolchain)",
            "flags: \(Self.cxxFlags.joined(separator: " "))",
            "runtime:",
        ] + runtimeInputs.split(separator: "\n").map { "  \($0)" }).joined(separator: "\n") + "\n"
        let stampPath = "\(out)/.inputs"
        let archive = "\(out)/swift_static/wasi/lib_FoundationICU.a"
        if let built = try? String(contentsOfFile: stampPath, encoding: .utf8), built == stamp,
           fileManager.fileExists(atPath: archive) {
            step("icu", "already built from these inputs in \(out)")
            try check(out: out, sysroot: sysroot, work: work)
            return
        }

        step("tools")
        try ensureBuildTools()
        guard let cmake = which("cmake") else { throw CheckFailure("no cmake on PATH") }

        step("icu", "swift-foundation-icu \(commit) for \(Self.triple) (\(jobs) jobs)")
        let build = "\(work)/build"
        let install = "\(work)/install"
        try? fileManager.removeItem(atPath: build)
        try? fileManager.removeItem(atPath: install)
        try fileManager.createDirectory(atPath: build, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\(bin):" + (environment["PATH"] ?? "/usr/bin:/bin")
        // As build-script's wasiswiftsdk.py configures it for
        // wasm32-unknown-wasip1 (through corelibs Foundation's CMake): the
        // WASI system, the target triple, the sysroot, the compilers forced
        // (CMake can't link a test program without the runtime's libraries),
        // a static library. Its project names Swift too, for its CMake
        // exports alone: no Swift is compiled.
        try stream(cmake, [
            "-G", "Ninja", "-S", source, "-B", build,
            "-DCMAKE_BUILD_TYPE=Release",
            "-DCMAKE_SYSTEM_NAME=WASI", "-DCMAKE_SYSTEM_PROCESSOR=wasm32",
            "-DCMAKE_C_COMPILER=\(bin)/clang", "-DCMAKE_CXX_COMPILER=\(bin)/clang++",
            "-DCMAKE_Swift_COMPILER=\(bin)/swiftc",
            "-DCMAKE_C_COMPILER_TARGET=\(Self.triple)", "-DCMAKE_CXX_COMPILER_TARGET=\(Self.triple)",
            "-DCMAKE_Swift_COMPILER_TARGET=\(Self.triple)",
            "-DCMAKE_C_COMPILER_FORCED=TRUE", "-DCMAKE_CXX_COMPILER_FORCED=TRUE", "-DCMAKE_Swift_COMPILER_FORCED=TRUE",
            "-DCMAKE_SYSROOT=\(sysroot)",
            "-DCMAKE_AR=\(bin)/llvm-ar", "-DCMAKE_RANLIB=\(bin)/llvm-ranlib",
            "-DCMAKE_C_FLAGS=\(Self.cxxFlags.joined(separator: " "))",
            "-DCMAKE_CXX_FLAGS=\(Self.cxxFlags.joined(separator: " "))",
            "-DCMAKE_Swift_FLAGS=-sdk \(sysroot)",
            "-DBUILD_SHARED_LIBS=FALSE",
            "-DCMAKE_INSTALL_PREFIX=/usr",
        ], environment: environment)
        try stream(cmake, ["--build", build, "--parallel", "\(jobs)"], environment: environment)
        var installEnvironment = environment
        installEnvironment["DESTDIR"] = install
        try stream(cmake, ["--install", build], environment: installEnvironment)

        step("package", out)
        let installed = "\(install)/usr/lib/swift_static"
        for path in ["\(installed)/wasi/lib_FoundationICU.a", "\(installed)/_foundation_unicode/module.modulemap"]
        where !fileManager.fileExists(atPath: path) {
            throw CheckFailure("the install made no \(path)")
        }
        try? fileManager.removeItem(atPath: "\(out)/swift_static")
        try fileManager.createDirectory(atPath: "\(out)/swift_static/wasi", withIntermediateDirectories: true)
        try fileManager.copyItem(atPath: "\(installed)/wasi/lib_FoundationICU.a", toPath: archive)
        try stream("/usr/bin/env", ["cp", "-a", "\(installed)/_foundation_unicode", "\(out)/swift_static/_foundation_unicode"])
        let info = [
            "ICU for \(Self.triple) (Isomer's Swift SDKs: sdk-check build-threads-icu), for FoundationInternationalization",
            "built by \(toolchain)",
            "",
            "source: swift-foundation-icu https://github.com/apple/swift-foundation-icu.git \(commit)",
            "sysroot: the threads runtime's WASI.sdk (ICU-BUILD-INFO.txt's sibling BUILD-INFO.txt)",
            "flags: C/C++ for \(Self.triple): \(Self.cxxFlags.joined(separator: " ")), CMake's Release (-O3 -DNDEBUG)",
            "data: ICU's, packaged in the archive (icu_packaged_data.cpp)",
        ]
        try (info.joined(separator: "\n") + "\n").write(toFile: "\(out)/ICU-BUILD-INFO.txt", atomically: true, encoding: .utf8)

        try check(out: out, sysroot: sysroot, work: work)
        try stamp.write(toFile: stampPath, atomically: true, encoding: .utf8)
        #endif
    }

    /// The archive is what the threads target needs: every member wasm,
    /// ICU's data in it, its mutexes libc++'s (U_HAVE_ATOMICS: swift.org's
    /// umtx_lock is an empty function), and the whole of it linking into a
    /// shared memory with atomics (alone, swift.org's doesn't: "'atomics'
    /// feature must be used in order to use shared memory").
    func check(out: String, sysroot: String, work: String) throws {
        step("icu check", out)
        let archive = "\(out)/swift_static/wasi/lib_FoundationICU.a"
        var problems: [String] = []
        let members = try runChecked("\(bin)/llvm-ar", ["t", archive]).split(separator: "\n")
        let formats = try ProcessRunner.run("\(bin)/llvm-objdump", ["-f", archive]).stdout
            .split(separator: "\n").filter { $0.contains("file format") && !$0.contains("file format wasm") }
        if !formats.isEmpty { problems.append("not wasm: \(formats.prefix(3).joined(separator: "; "))") }
        print("lib_FoundationICU.a: \(members.count) members, \(formats.isEmpty ? "all wasm" : "\(formats.count) not wasm")")
        let symbols = try ProcessRunner.run("\(bin)/llvm-nm", ["-j", "--defined-only", archive]).stdout
            .split(separator: "\n").map(String.init)
        if let data = symbols.first(where: { $0.hasPrefix("icudt") && $0.hasSuffix("_dat") }) {
            print("ICU's data in the archive: \(data)")
        } else {
            problems.append("no icudt<N>_dat: ICU's data isn't packaged in the archive")
        }
        // ICU's platform.h turns U_HAVE_ATOMICS off on WASI without
        // _REENTRANT (-pthread): then its UMutex is no lock at all.
        let undefined = try ProcessRunner.run("\(bin)/llvm-nm", ["-j", "--undefined-only", archive]).stdout
            .split(separator: "\n")
        if undefined.contains(where: { $0.contains("5mutex4lock") }) {
            print("ICU's mutexes are libc++'s std::mutex (U_HAVE_ATOMICS)")
        } else {
            problems.append("no std::mutex::lock referenced: ICU built without U_HAVE_ATOMICS (no -pthread?)")
        }
        // The whole archive in a shared memory, as the threads toolset links
        // (wasm-ld checks every object's atomics and bulk-memory features);
        // what it leaves undefined is the program's link's to resolve.
        let wasm = "\(work)/shared-memory-link.wasm"
        let link = try ProcessRunner.run("\(bin)/wasm-ld", [
            "--shared-memory", "--import-memory", "--export-memory", "--max-memory=1073741824", "--no-entry",
            "--unresolved-symbols=ignore-all", "--whole-archive", archive, "--no-whole-archive", "-o", wasm,
        ])
        if link.status == 0 {
            print("the whole archive links into a shared memory (wasm-ld --shared-memory)")
        } else {
            problems.append("wasm-ld --shared-memory refuses it: \(link.stderr.split(separator: "\n").prefix(3).joined(separator: "; "))")
        }
        try? FileManager.default.removeItem(atPath: wasm)
        try report("threads ICU", Self.triple, problems: problems)
    }
}

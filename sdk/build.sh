#!/bin/bash
# Builds one of Isomer's Swift SDKs: swift.org's SDK for the target with
# corelibs Foundation taken out and Isomer's Foundation family put in, so that
# every `import Foundation` built with it is Isomer's
# (docs/hermetic_toolchains.md in AttilaTheFun/isomer).
#
#   sdk/build.sh <sdk> [--out=DIR] [--work=DIR]
#
#   android          swift.org's Android bundle, every architecture in it
#                    switched: aarch64, x86_64 and armv7
#   android-<arch>   the same bundle with that architecture alone switched
#                    (a quicker build; the others stay swift.org's)
#   wasm             swift.org's WebAssembly bundle, wasm32-unknown-wasip1
#   wasm-threads     the same bundle with a second target beside it,
#                    wasm32-unknown-wasip1-threads: Swift's Concurrency on
#                    guest threads (swiftlang/swift#92018 on 6.4.2) and C++
#                    exceptions (the standard exnref proposal) in its libc++,
#                    built from upstream's sources and sdk/patches by
#                    `sdk-check build-threads-runtime` (swift.org publishes
#                    none for 6.4.2), with Isomer's Foundation family for both
#                    targets. Its archive is …_wasm-threads.artifactbundle
#                    .tar.gz; rules_swift registers it as a second wasm_sdk
#                    tag, `threads = True`, and reads the threads target's
#                    swift-sdk.json alone (rules_swift takes the one file of
#                    that name, so the wasip1 target's is
#                    wasip1-swift-sdk.json in this bundle)
#   <any>-i18n       the same with FoundationInternationalization in
#                    Foundation (dates, numbers, lists and measurements
#                    formatted as on Apple's platforms) and the SDK's ICU
#                    linked for it: android-i18n, wasm-i18n,
#                    wasm-exceptions-i18n, wasm-threads-i18n (whose threads
#                    target's ICU is built here, `sdk-check
#                    build-threads-icu`: swift.org's is built without
#                    threads, its locks empty). Its archive is named for the
#                    variant (…_android-i18n.artifactbundle.tar.gz); the
#                    bundle inside is the plain one's name.
#
# Runs on Linux (Ubuntu 24.04, arm64 or x86_64: a Shireworks container of
# Visor's agent image, or GitHub's ubuntu-24.04 runner), never on a Mac's own
# disk. It needs curl, git, tar, gzip, unzip and sha256sum, and the libraries
# swift.org's toolchain runs on; everything else it downloads, each download
# checked against the checksum below.
#
# Steps (each prints a line as it starts; build, assemble and check once per
# architecture):
#   fetch      swift.org's 6.4.2 toolchain for this host, the SDK's artifact
#              bundle (the one rules_swift registers for `swift.android_sdk()`
#              or `swift.wasm_sdk()`), and for Android the NDK the bundle's
#              setup script links to (r30, isomer's)
#   deps       swift-foundation's dependencies at the 6.4.2 release, cloned
#              beside the package (SWIFTCI_USE_LOCAL_DEPS, as Swift's own CI
#              builds it): a local package may carry unsafe flags, a versioned
#              one may not, and swift-collections' modules need link names too
#   prune      the stock bundle unpacked, corelibs Foundation taken out of
#              each switched architecture's static resources
#   build      the family built by SwiftPM, -c release, against the pruned
#              bundle (no corelibs module to find by mistake), each Swift
#              module with `-module-link-name <its name>`
#   assemble   the family's modules and archives put in, the helpers folded
#              into the archives clients autolink
#   pack       the bundle archived reproducibly (sorted, clamped times, no
#              owners), named as swift.org's so rules_swift takes it by
#              checksum from a --distdir; its sha256 beside it
#   check      a client package built and linked against the new bundle:
#              what `import Foundation` autolinks, and that the program has
#              Isomer's Foundation and nothing of corelibs'; on wasm the
#              program is also run, under the toolchain's WasmKit, and so are
#              two swift-testing tests that use Foundation and Foundation's
#              own (Isomer/Tests/FoundationTests). Then sdk-check
#              (sdk/check, a Swift program built by the same toolchain) on
#              the bundle, for each of its modules the build made:
#                autolink   `import M` autolinks -lM, and every library an
#                           import names is in the SDK or the platform's
#                           sysroot (a module built without its link name
#                           links nothing for a build system that lists no
#                           SDK archive, as none does)
#                pairing    a client of each module's public globals, statics
#                           and conformances needs nothing the SDK's archives
#                           don't define: module and archive from one build
#                undefined  every archive's undefined symbols resolve against
#                           the SDK's archives and the platform's libraries at
#                           the SDK's minimum (Android's API $API libc, libm,
#                           libdl and liblog stubs; WASI's libc)
#              Any failure fails the build: no bundle is published that a
#              consumer at the SDK's minimum can't link.
#
# Only static resources change: rules_swift links Swift statically. Android's
# dynamic resources (swift-<arch>/) stay swift.org's; wasm has none apart
# (its bundle's swift/ directory holds no Foundation).
# FoundationInternationalization is in only the -i18n variant, where
# Foundation re-exports it and it autolinks the SDK's own ICU
# (lib_FoundationICU.a and _foundation_unicode/, which every variant keeps as
# swift.org ships them; the threads target, which swift.org's bundle hasn't,
# has ICU only in wasm-threads-i18n, built for it here). Without it an app links no ICU at all: the plain SDK
# is for apps that format nothing with Foundation, the -i18n one for those
# that do (ICU's data is most of an app's size: tens of megabytes, which the
# web's icu_locales trims).
set -euo pipefail
umask 022

REPO="$(cd "$(dirname "$0")/.." && pwd)"

usage() { echo "usage: sdk/build.sh <android|android-aarch64|android-x86_64|android-armv7|wasm|wasm-exceptions|wasm-threads>[-i18n] [--out=DIR] [--work=DIR]" >&2; exit 2; }
[ $# -ge 1 ] || usage
TARGET=$1; shift
# The variant: -i18n, FoundationInternationalization in Foundation.
I18N=0
case "$TARGET" in *-i18n) I18N=1; TARGET="${TARGET%-i18n}" ;; esac
# The threads SDK: wasm's bundle with wasm32-unknown-wasip1-threads beside
# its target (with -i18n, ICU built for it: sdk-check build-threads-icu).
THREADS=0
[ "$TARGET" != wasm-threads ] || THREADS=1
# C++ exceptions on wasm32-unknown-wasip1: its runtime built here, its C++
# runtimes and every module that links them taking WebAssembly exceptions
# (the exnref proposal), with the CxxStdlib overlay. The wasm-exceptions
# SDKs (and the threads SDK, whose threads target has them anyway) have them;
# the plain wasm SDKs keep swift.org's runtime, without them, so that their
# programs run on browsers before WebAssembly's exceptions (Chrome 137,
# Firefox 131, Safari 18.4).
EXCEPTIONS=0
case "$TARGET" in
    wasm-exceptions) EXCEPTIONS=1; TARGET=wasm ;;
    wasm-threads) EXCEPTIONS=1 ;;
esac
OUT="$REPO/.build/isomer-sdk/out"
WORK="$REPO/.build/isomer-sdk/work"
for arg in "$@"; do
    case "$arg" in
        --out=*) OUT="${arg#--out=}" ;;
        --work=*) WORK="${arg#--work=}" ;;
        *) usage ;;
    esac
done

# --- what is built ------------------------------------------------------------

SWIFT_VERSION=6.4.2
# The SDKs' checksums are rules_swift's for 6.4.2 (its
# swift_release_metadata.json, in the project registry's 4.2.2.isomer.3), and
# their URLs where rules_swift downloads them from (swift_sdk_releases.bzl).
case "$TARGET" in
    android|android-aarch64|android-x86_64|android-armv7)
        PLATFORM=android
        if [ "$TARGET" = android ]; then ARCHES=(aarch64 x86_64 armv7); else ARCHES=("${TARGET#android-}"); fi
        BUNDLE=swift-$SWIFT_VERSION-RELEASE_android.artifactbundle
        SDK_URL=https://download.swift.org/swift-$SWIFT_VERSION-release/android-sdk/swift-$SWIFT_VERSION-RELEASE/$BUNDLE.tar.gz
        SDK_SHA256=4d6ad63ea74becd58e123ff58b1b48c3be5ec0db0dff0ea5abe37ac007dd3233
        # The SDK's minimum Android API: what every library in it is
        # compiled for, so that it links for an app at that API or later.
        # swift.org builds its bundle at 23 (the lowest of its swift-sdk.json's
        # triples, which rules_swift reads as the SDK's minimum and fails
        # a target below), and so is everything built here: compiled for a
        # higher API, swift-foundation takes Bionic's newer functions
        # (getgrgid_r and getgrnam_r are API 24's), and an app at 23 fails
        # to link. The pack step holds swift-sdk.json to it, and the check
        # step resolves every archive against this API's libc. armv7's
        # triple, `armv7-unknown-linux-android23`, the compiler takes as
        # androideabi.
        API=23
        ;;
    wasm|wasm-threads)
        PLATFORM=wasi
        # wasm32-threads: the threads SDK's second target.
        if [ $THREADS = 1 ]; then ARCHES=(wasm32 wasm32-threads); else ARCHES=(wasm32); fi
        BUNDLE=swift-$SWIFT_VERSION-RELEASE_wasm.artifactbundle
        SDK_URL=https://download.swift.org/swift-$SWIFT_VERSION-release/wasm-sdk/swift-$SWIFT_VERSION-RELEASE/$BUNDLE.tar.gz
        SDK_SHA256=83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5
        ;;
    *) echo "unknown SDK $TARGET" >&2; usage ;;
esac
# The archive is named for the variant, so a URL says which it is: swift.org's
# name (`…_android.artifactbundle.tar.gz`, which rules_swift's default
# download is), or with -i18n after the platform. rules_swift finds the
# bundle inside by its one .artifactbundle directory, whatever the archive's
# name, so the directory keeps swift.org's.
if [ $THREADS = 1 ] && [ $I18N = 1 ]; then
    ARCHIVE_NAME="${BUNDLE%.artifactbundle}-threads-i18n.artifactbundle.tar.gz"
elif [ $EXCEPTIONS = 1 ] && [ $THREADS = 0 ] && [ $I18N = 1 ]; then
    ARCHIVE_NAME="${BUNDLE%.artifactbundle}-exceptions-i18n.artifactbundle.tar.gz"
elif [ $EXCEPTIONS = 1 ] && [ $THREADS = 0 ]; then
    ARCHIVE_NAME="${BUNDLE%.artifactbundle}-exceptions.artifactbundle.tar.gz"
elif [ $I18N = 1 ]; then
    ARCHIVE_NAME="${BUNDLE%.artifactbundle}-i18n.artifactbundle.tar.gz"
elif [ $THREADS = 1 ]; then
    ARCHIVE_NAME="${BUNDLE%.artifactbundle}-threads.artifactbundle.tar.gz"
else
    ARCHIVE_NAME="$BUNDLE.tar.gz"
fi

# The triple SwiftPM is given (a key of the bundle's swift-sdk.json), and the
# architecture's static resources, relative to the unpacked bundle. Android's
# bundle has a directory per architecture; wasm's one, beside its embedded
# Swift variant (which has no Foundation and is left alone).
triple_of() {
    case "$PLATFORM" in
        android) echo "$1-unknown-linux-android$API" ;;
        wasi) if [ "$1" = wasm32-threads ]; then echo "wasm32-unknown-wasip1-threads"; else echo "wasm32-unknown-wasip1"; fi ;;
    esac
}
static_rel_of() {
    case "$PLATFORM" in
        android) echo "swift-android/swift-resources/usr/lib/swift_static-$1" ;;
        wasi) echo "swift-$SWIFT_VERSION-RELEASE_wasm/$(triple_of "$1")/swift.xctoolchain/usr/lib/swift_static" ;;
    esac
}
# clang's name for a wasm triple: its sysroot's lib/ and include/ directories.
clang_triple_of() { triple_of "$1" | sed 's/-unknown-/-/'; }
# What SwiftPM's --swift-sdk names: Android's triple selects its variant, but
# wasm's bundle has two SDKs for one triple (Swift and embedded Swift), so the
# artifact's id.
swift_sdk_of() {
    case "$PLATFORM" in
        android) triple_of "$1" ;;
        wasi) if [ "$1" = wasm32-threads ]; then echo "swift-$SWIFT_VERSION-RELEASE_wasm-threads"; else echo "swift-$SWIFT_VERSION-RELEASE_wasm"; fi ;;
    esac
}

# swift.org's toolchain for this host: the SDK needs its compiler exactly.
case "$(uname -m)" in
    aarch64|arm64)
        TOOLCHAIN_PLATFORM=ubuntu24.04-aarch64
        TOOLCHAIN_SHA256=307772afcc0b9501faa4797eb4197076facf5768593a0d8d2b83615c95b0040e ;;
    x86_64)
        TOOLCHAIN_PLATFORM=ubuntu24.04
        TOOLCHAIN_SHA256=2e9ebec040ad459dd89a6d093a02d8314939135104850fae4d5c0f174fb3ba8c ;;
    *) echo "no swift.org toolchain for $(uname -m)" >&2; exit 1 ;;
esac
TOOLCHAIN_URL=https://download.swift.org/swift-$SWIFT_VERSION-release/${TOOLCHAIN_PLATFORM//[.]/}/swift-$SWIFT_VERSION-RELEASE/swift-$SWIFT_VERSION-RELEASE-$TOOLCHAIN_PLATFORM.tar.gz

# The Android NDK, isomer's (hermetic_android_toolchains' r30). Google
# publishes its sha1 (5107f898313790e449e87eee2183d9a20602dee9); this is the
# same archive's sha256. Only its sysroot and clang headers are used, and only
# on the host: its programs are x86_64 Linux's. (wasm's bundle carries its
# own sysroot, WASI.sdk.)
# WasmKit 0.5.0's CLI, which runs the threads target's programs (`run
# --wasi-threads`): the toolchain's own wasmkit (0.3.1) rejects shared memory.
case "$(uname -m)" in
    aarch64|arm64)
        WASMKIT_ASSET=wasmkit-aarch64-swift-linux-musl.tar.gz
        WASMKIT_SHA256=c05933969ad1db2b1671509c0ec0e7f938367ab67a8fe5bdd08664abd976c6b3 ;;
    x86_64)
        WASMKIT_ASSET=wasmkit-x86_64-swift-linux-musl.tar.gz
        WASMKIT_SHA256=395d83ad8598fcbd58f2bdd1c2d3d6fa50ea741a80d7efc2bcd4c4af4c8d2348 ;;
esac
WASMKIT_URL=https://github.com/swiftwasm/WasmKit/releases/download/0.5.0/$WASMKIT_ASSET

NDK_URL=https://dl.google.com/android/repository/android-ndk-r30-linux.zip
NDK_SHA256=753611f410d002cfcd3f3dc2ef49aad532089d3180b436c060a90bf0fcb64df2

# swift-foundation's dependencies at the commits its 6.4.2 release takes
# (isomer's Package.resolved has the same): swift-collections by its
# version, the others by their swift-6.4.2-RELEASE tags. swift-foundation-icu
# is only resolved: Isomer's ICU patch links the SDK's ICU instead.
DEPS=(
    "swift-collections https://github.com/apple/swift-collections.git 1.1.6 c11818f3cae0780656baa430b49e7f163f08dffd"
    "swift-syntax https://github.com/swiftlang/swift-syntax.git swift-6.4.2-RELEASE 050f1a346fbbac0ca2cfb15a95274f7bd1cf0ccf"
    "swift-foundation-icu https://github.com/apple/swift-foundation-icu.git swift-6.4.2-RELEASE f986d0728da0766cf81f371521b909d4a11681d2"
)

# What clients import, built with their dependencies (by target: SwiftPM
# builds an automatic library product only as a dependency): every module
# the build makes for the target goes into the SDK. FoundationNetworking too
# on wasm, whose stock SDK has none: Isomer's is a module that re-exports its
# Foundation's URLSession, so code written for Linux's
# `#if canImport(FoundationNetworking)` sees the one URLSession there as well.
TARGETS=(Foundation FoundationNetworking CoreGraphics Combine OSLog os IsomerFoundation)
# The helpers no client imports by name, folded into the archive a client
# does autolink (below). CWasiThreadIdentity is Foundation's on wasm only; a
# helper the build didn't make is skipped.
FOLD_INTO_ESSENTIALS=(DequeModule InternalCollectionsUtilities OrderedCollections _RopeModule _FoundationCShims)
FOLD_INTO_FOUNDATION=(IsomerFoundation IsomerDispatchTime CWasiThreadIdentity)
# The archives every build must have made.
REQUIRED_ARCHIVES=(Foundation FoundationNetworking FoundationEssentials IsomerFoundation IsomerDispatchTime CoreGraphics Combine OSLog os
    DequeModule InternalCollectionsUtilities OrderedCollections _RopeModule _FoundationCShims)
# The -i18n variant: Foundation's dependency on IsomerFoundationInternationalization
# (Package.swift's ISOMER_FOUNDATION_INTERNATIONALIZATION) builds it and
# FoundationInternationalization, which clients autolink through Foundation's
# re-export, as they do Foundation: nothing to fold. FoundationInternationalization
# asks its clients for the SDK's ICU, _FoundationICU (Package.swift's
# ISOMER_SWIFT_SDK block).
[ $I18N = 0 ] || REQUIRED_ARCHIVES+=(FoundationInternationalization IsomerFoundationInternationalization)
# On wasm, whose stock SDK has no libdispatch, Isomer's Dispatch
# (Package.swift's ISOMER_DISPATCH): Foundation depends on it there and
# re-exports it, as Apple's Foundation does Dispatch. Its own archive, which
# `import Dispatch` alone autolinks.
DISPATCH=0
if [ "$PLATFORM" = wasi ]; then DISPATCH=1; REQUIRED_ARCHIVES+=(Dispatch); fi

# Corelibs' Foundation in the stock SDK: its Swift modules, its archives and
# what they alone link (CoreFoundation and its shims; on Android curl,
# libxml2 and OpenSSL, which wasm's bundle keeps in its WASI.sdk sysroot,
# left as it is). On wasm also what is built on corelibs Foundation and would
# bring it back: XCTest (its module crashes the compiler against this
# Foundation, `_BridgedStoredNSError` not found, and libXCTest.a wants
# corelibs' symbols) and swift-testing's Foundation overlay
# (_Testing_Foundation, loaded by `import Testing` beside `import
# Foundation`). The overlays' declarations go with them: swift-testing's
# Testing.swiftcrossimport names a Foundation overlay, and a CoreGraphics one
# that only Apple's SDKs carry, which this SDK's CoreGraphics would now ask
# for ("no such module '_Testing_CoreGraphics'"). Testing itself stays: it
# links against this FoundationEssentials (the check runs a test).
# Android's static resources have neither XCTest nor Testing.
case "$PLATFORM" in
    android)
        CORELIBS_MODULES=(Foundation FoundationNetworking FoundationXML FoundationEssentials FoundationInternationalization _FoundationCollections)
        CORELIBS_ARCHIVES=(Foundation FoundationNetworking FoundationXML FoundationEssentials FoundationInternationalization
            _FoundationCollections _FoundationCShims CoreFoundation _CFURLSessionInterface _CFXMLInterface curl xml2 ssl crypto)
        CORELIBS_OTHER=()
        ;;
    wasi)
        CORELIBS_MODULES=(Foundation FoundationXML FoundationEssentials FoundationInternationalization _FoundationCollections
            XCTest _Testing_Foundation)
        CORELIBS_ARCHIVES=(Foundation FoundationXML FoundationEssentials FoundationInternationalization
            _FoundationCollections _FoundationCShims CoreFoundation _CFXMLInterface XCTest _Testing_Foundation)
        CORELIBS_OTHER=(Testing.swiftcrossimport/Foundation.swiftoverlay Testing.swiftcrossimport/CoreGraphics.swiftoverlay)
        ;;
esac

# --- helpers ------------------------------------------------------------------

DOWNLOADS="$WORK/downloads"
TOOLCHAIN="$WORK/toolchain"
NDK="$WORK/ndk"
PRUNED="$WORK/pruned"           # the stock bundle, corelibs out: what goes out
BUILD_SDKS="$WORK/sdks/build"   # a copy of it set up to build with
CHECK_SDKS="$WORK/sdks/check"   # the finished bundle set up to check
BIN="$TOOLCHAIN/usr/bin"

step() { echo; echo "=== $* ($(date -u +%H:%M:%S))"; }
human() { numfmt --to=iec --suffix=B "$1" 2>/dev/null || echo "$1 bytes"; }
size_of() { stat -c %s "$1"; }
sha256_of() { sha256sum "$1" | cut -d' ' -f1; }

# fetch <url> <sha256> <file>: downloaded once, checked every time.
fetch() {
    local url=$1 sha=$2 file="$DOWNLOADS/$3"
    if [ ! -f "$file" ] || [ "$(sha256_of "$file")" != "$sha" ]; then
        echo "downloading $url"
        curl -fL --retry 3 -sS -o "$file.part" "$url"
        mv "$file.part" "$file"
    fi
    [ "$(sha256_of "$file")" = "$sha" ] || { echo "$file: sha256 is not $sha" >&2; exit 1; }
    echo "$3: $(human "$(size_of "$file")"), sha256 $sha"
}

# set_up <dir containing the bundle>: Android's bundle's own setup script
# links the NDK's sysroot and clang headers into it, as a user does once
# after `swift sdk install`. Only on copies: what goes out stays as
# swift.org shipped it. wasm's bundle needs nothing.
set_up() {
    [ "$PLATFORM" = android ] || return 0
    ANDROID_NDK_HOME="$NDK" bash "$1/$BUNDLE/swift-android/scripts/setup-android-sdk.sh"
}

# The libraries an object's `import`s autolink: its
# .swift1_autolink_entries section (what `llvm-objdump -s -j` shows), read
# whole, its NUL-separated entries one a line. (objdump's text column wraps
# entries across lines, and a parse of it loses some.)
autolinks_of() {
    local section copy
    section="$(mktemp)"; copy="$(mktemp)"
    "$BIN/llvm-objcopy" --dump-section=.swift1_autolink_entries="$section" "$1" "$copy"
    tr '\0' '\n' < "$section"
    rm -f "$section" "$copy"
}

# SwiftPM compiles a package's C and C++ with the clang first on PATH (the
# toolset's rootPath has none), which in a container is the image's
# (/usr/bin/clang, Ubuntu's 18). Every wasm target's toolset asks clang for
# `-mllvm -wasm-use-legacy-eh=false`, an option of LLVM 20 and later, so their
# builds run with this toolchain's clang (21, the SDK's) first on PATH, as a
# swift.org toolchain installed is.
swiftpm_env() {
    case "$1" in
        wasm32*) echo "PATH=$BIN:$PATH" ;;
        *) echo "PATH=$PATH" ;;
    esac
}

# --- fetch --------------------------------------------------------------------

step fetch "$TARGET$([ $I18N = 0 ] || echo ' (-i18n: with FoundationInternationalization)'): ${ARCHES[*]}"
[ "$(uname -s)" = Linux ] || { echo "sdk/build.sh runs on Linux (a container), not $(uname -s)" >&2; exit 1; }
mkdir -p "$DOWNLOADS" "$OUT"
fetch "$TOOLCHAIN_URL" "$TOOLCHAIN_SHA256" "swift-$SWIFT_VERSION-RELEASE-$TOOLCHAIN_PLATFORM.tar.gz"
fetch "$SDK_URL" "$SDK_SHA256" "$BUNDLE.tar.gz"
[ "$PLATFORM" != android ] || fetch "$NDK_URL" "$NDK_SHA256" android-ndk-r30-linux.zip
[ $THREADS = 0 ] || fetch "$WASMKIT_URL" "$WASMKIT_SHA256" "wasmkit-0.5.0-$WASMKIT_ASSET"

if [ ! -x "$BIN/swift" ] || [ "$(cat "$TOOLCHAIN/.sha256" 2>/dev/null)" != "$TOOLCHAIN_SHA256" ]; then
    rm -rf "$TOOLCHAIN"; mkdir -p "$TOOLCHAIN"
    tar -xzf "$DOWNLOADS/swift-$SWIFT_VERSION-RELEASE-$TOOLCHAIN_PLATFORM.tar.gz" -C "$TOOLCHAIN" --strip-components=1
    echo "$TOOLCHAIN_SHA256" > "$TOOLCHAIN/.sha256"
fi
"$BIN/swift" --version 2>&1 | sed -n 1p
if [ "$PLATFORM" = android ]; then
    if [ ! -f "$NDK/source.properties" ]; then
        rm -rf "$NDK" "$WORK/ndk.unzip"; mkdir -p "$WORK/ndk.unzip"
        unzip -q "$DOWNLOADS/android-ndk-r30-linux.zip" -d "$WORK/ndk.unzip" \
            'android-ndk-r30/source.properties' \
            'android-ndk-r30/toolchains/llvm/prebuilt/linux-x86_64/sysroot/*' \
            'android-ndk-r30/toolchains/llvm/prebuilt/linux-x86_64/lib/clang/*'
        mv "$WORK/ndk.unzip/android-ndk-r30" "$NDK"; rmdir "$WORK/ndk.unzip"
    fi
    echo "NDK $(sed -n 's/^Pkg.Revision = //p' "$NDK/source.properties"): its sysroot and clang headers"
fi
# The checks' program (the check step), for this machine, by this toolchain.
"$BIN/swift" build --package-path "$REPO/sdk/check" --scratch-path "$WORK/sdk-check" -c release --product sdk-check
SDK_CHECK="$WORK/sdk-check/release/sdk-check"
[ -x "$SDK_CHECK" ] || { echo "sdk-check did not build" >&2; exit 1; }
if [ $THREADS = 1 ]; then
    rm -rf "$WORK/wasmkit-0.5.0"; mkdir -p "$WORK/wasmkit-0.5.0"
    tar -xzf "$DOWNLOADS/wasmkit-0.5.0-$WASMKIT_ASSET" -C "$WORK/wasmkit-0.5.0"
    WASMKIT="$(find "$WORK/wasmkit-0.5.0" -type f -name wasmkit -perm -u+x | head -1)"
    [ -n "$WASMKIT" ] || { echo "no wasmkit in $WASMKIT_ASSET" >&2; exit 1; }
    echo "WasmKit $("$WASMKIT" --version), for the threads target's programs"
    # The threads target's runtime, built from upstream's sources and
    # sdk/patches (kept when built before from the same inputs).
    THREADS_RUNTIME="$WORK/threads-runtime/out/wasm32-unknown-wasip1-threads"
    "$SDK_CHECK" build-threads-runtime --bin "$BIN" --patches "$REPO/sdk/patches" \
        --work "$WORK/threads-runtime" --out "$WORK/threads-runtime/out"
fi
if [ "$PLATFORM" = wasi ] && [ $EXCEPTIONS = 1 ]; then
    # The single-threaded target's runtime the same way, laid over swift.org's
    # (below): its C++ runtimes with WebAssembly exceptions and its stdlib
    # with the CxxStdlib overlay, neither of which swift.org's has.
    WASIP1_RUNTIME="$WORK/wasip1-runtime/out/wasm32-unknown-wasip1"
    "$SDK_CHECK" build-threads-runtime --triple wasm32-unknown-wasip1 --bin "$BIN" --patches "$REPO/sdk/patches" \
        --work "$WORK/wasip1-runtime" --out "$WORK/wasip1-runtime/out"
fi

# --- deps ---------------------------------------------------------------------

step deps
mkdir -p "$WORK/deps"
for dep in "${DEPS[@]}"; do
    read -r name url ref commit <<< "$dep"
    dir="$WORK/deps/$name"
    if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" != "$commit" ]; then
        rm -rf "$dir"
        git -c advice.detachedHead=false clone -q --depth 1 --branch "$ref" "$url" "$dir"
    fi
    [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || { echo "$name at $ref is not $commit" >&2; exit 1; }
    git -C "$dir" checkout -q -- Package.swift
    echo "$name $ref ($commit)"
done
# swift-collections' modules carry their link names too, as this package's
# do (Package.swift's ISOMER_SWIFT_SDK): FoundationEssentials imports them.
# And no module hash in their objects, as this package's (the same block).
cat >> "$WORK/deps/swift-collections/Package.swift" <<'EOF'

// Isomer's Swift SDK build (isomer_hermetic_toolchains' sdk/build.sh): each
// module carries its link name, its objects no module hash, and is compiled
// into one object, as swift-foundation's are there.
for target in package.targets where target.type == .regular {
    target.swiftSettings = (target.swiftSettings ?? []) + [
        .unsafeFlags(["-module-link-name", target.name, "-Xfrontend", "-disable-incremental-llvm-codegen",
                      "-num-threads", "0"]),
    ]
}
EOF

# The package built from a copy under a fixed name: SwiftPM names a root
# package after its directory and compiles every module with that
# `-package-name`, which its .swiftmodule records, so a checkout named
# otherwise (isomer_hermetic_toolchains, a CI runner's) would make other
# modules. swift-foundation is the name isomer gives these modules too.
PACKAGE="$WORK/package/swift-foundation"
rm -rf "$WORK/package"; mkdir -p "$PACKAGE"
tar -C "$REPO" --exclude=./.git --exclude=./.build --exclude=./.swiftpm -cf - . | tar -C "$PACKAGE" -xf -
echo "the package: $REPO, copied to $PACKAGE"
# wasm-threads-i18n: ICU for the threads target, from swift-foundation-icu
# (above) against the threads runtime's sysroot, with atomics and pthreads
# (swift.org's ICU, wasm32-unknown-wasip1's, has neither: it would link into
# a shared memory, but its locks are empty functions, so threads that format
# at once race in its caches).
if [ $THREADS = 1 ] && [ $I18N = 1 ]; then
    THREADS_ICU="$WORK/threads-icu/out"
    "$SDK_CHECK" build-threads-icu --bin "$BIN" --source "$WORK/deps/swift-foundation-icu" --runtime "$THREADS_RUNTIME" \
        --work "$WORK/threads-icu" --out "$THREADS_ICU"
fi

# --- prune ----------------------------------------------------------------------

step prune "the stock bundle, corelibs Foundation out of ${ARCHES[*]}"
rm -rf "$PRUNED"; mkdir -p "$PRUNED"
tar -xzf "$DOWNLOADS/$BUNDLE.tar.gz" -C "$PRUNED"
# The threads SDK: the runtime as a second target beside the stock one, with
# a swift-sdk.json and toolset.json of its own. rules_swift reads the one
# swift-sdk.json info.json names (the threads target's: its `threads = True`
# tag wants that triple), so the stock target's is renamed; SwiftPM reads
# every artifact, by id: swift-6.4.2-RELEASE_wasm (wasm32-unknown-wasip1) and
# swift-6.4.2-RELEASE_wasm-threads.
if [ $THREADS = 1 ]; then
    WASM_SDK_DIR="$PRUNED/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm"
    THREADS_DIR="$WASM_SDK_DIR/wasm32-unknown-wasip1-threads"
    cp -a "$THREADS_RUNTIME" "$THREADS_DIR"
    rm -f "$THREADS_DIR/.inputs"
    # -i18n: its ICU where swift.org's wasip1 target has its own, in the
    # static resources (lib_FoundationICU.a in wasi/, _foundation_unicode/).
    if [ $I18N = 1 ]; then
        cp -a "$THREADS_ICU/swift_static/." "$THREADS_DIR/swift.xctoolchain/usr/lib/swift_static/"
        cp "$THREADS_ICU/ICU-BUILD-INFO.txt" "$THREADS_DIR/"
        echo "  in: the threads target's ICU (lib_FoundationICU.a $(human "$(size_of "$THREADS_ICU/swift_static/wasi/lib_FoundationICU.a")"), _foundation_unicode/)"
    fi
    mv "$WASM_SDK_DIR/wasm32-unknown-wasip1/swift-sdk.json" "$WASM_SDK_DIR/wasm32-unknown-wasip1/wasip1-swift-sdk.json"
    cat > "$THREADS_DIR/swift-sdk.json" <<'JSON'
{
  "schemaVersion" : "4.0",
  "targetTriples" : {
    "wasm32-unknown-wasip1-threads" : {
      "sdkRootPath" : "WASI.sdk",
      "swiftResourcesPath" : "swift.xctoolchain/usr/lib/swift_static",
      "swiftStaticResourcesPath" : "swift.xctoolchain/usr/lib/swift_static",
      "toolsetPaths" : [
        "toolset.json"
      ]
    }
  }
}
JSON
    # Threads (atomics, bulk memory, POSIX threads, local-exec TLS) for
    # every compile; WebAssembly exceptions for C and C++, whose runtimes
    # throw, as the standard proposal (LLVM 21 emits legacy EH unless told,
    # which WasmKit doesn't take). SwiftPM hands a toolset's C options to
    # swiftc too (as -Xcc, for the Clang importer), and swift-frontend
    # rejects `-Xcc -mllvm -Xcc -wasm-use-legacy-eh=false` ("Unknown command
    # line argument", an abort) unless its own LLVM was given the option
    # (-Xllvm) first: so Swift compiles take the same two LLVM options, which
    # also give the C++ a Swift module's Clang importer compiles the same EH.
    # Swift's own frames don't unwind: an exception that escapes into Swift
    # ends the program. The link: a shared
    # memory, imported and exported, with a maximum (wasi-threads' instances
    # share it), and libunwind, which libc++abi throws through (swiftc also
    # takes it from static-executable-args.lnk; rules_swift, which links by
    # itself, from here). rules_swift wants cxxCompiler's options to be
    # cCompiler's.
    # wasi-libc's <signal.h> is an #error without _WASI_EMULATED_SIGNAL, which
    # the C++ this SDK exists for includes (<csignal>), so it's defined for
    # every compile here and its library linked (-lwasi-emulated-signal):
    # signal() and raise() within the instance, no process signals.
    cat > "$THREADS_DIR/toolset.json" <<'JSON'
{
  "cCompiler" : {
    "extraCLIOptions" : [
      "-matomics", "-mbulk-memory", "-mthread-model", "posix", "-pthread", "-ftls-model=local-exec",
      "-fwasm-exceptions", "-mllvm", "-wasm-use-legacy-eh=false", "-D_WASI_EMULATED_SIGNAL"
    ]
  },
  "cxxCompiler" : {
    "extraCLIOptions" : [
      "-matomics", "-mbulk-memory", "-mthread-model", "posix", "-pthread", "-ftls-model=local-exec",
      "-fwasm-exceptions", "-mllvm", "-wasm-use-legacy-eh=false", "-D_WASI_EMULATED_SIGNAL"
    ]
  },
  "linker" : {
    "extraCLIOptions" : [
      "--import-memory", "--export-memory", "--shared-memory", "--max-memory=1073741824", "-lunwind",
      "-lwasi-emulated-signal"
    ]
  },
  "rootPath" : "swift.xctoolchain/usr/bin",
  "schemaVersion" : "1.0",
  "swiftCompiler" : {
    "extraCLIOptions" : [
      "-static-stdlib",
      "-Xcc", "-matomics", "-Xcc", "-mbulk-memory", "-Xcc", "-mthread-model", "-Xcc", "posix",
      "-Xcc", "-pthread", "-Xcc", "-ftls-model=local-exec",
      "-Xllvm", "-wasm-enable-eh", "-Xllvm", "-wasm-use-legacy-eh=false"
    ]
  }
}
JSON
    cat > "$PRUNED/$BUNDLE/info.json" <<JSON
{
  "artifacts" : {
    "swift-$SWIFT_VERSION-RELEASE_wasm" : {
      "type" : "swiftSDK",
      "variants" : [
        {
          "path" : "swift-$SWIFT_VERSION-RELEASE_wasm/wasm32-unknown-wasip1/wasip1-swift-sdk.json"
        }
      ],
      "version" : "0.0.1"
    },
    "swift-$SWIFT_VERSION-RELEASE_wasm-embedded" : {
      "type" : "swiftSDK",
      "variants" : [
        {
          "path" : "swift-$SWIFT_VERSION-RELEASE_wasm/wasm32-unknown-wasip1/embedded-swift-sdk.json"
        }
      ],
      "version" : "0.0.1"
    },
    "swift-$SWIFT_VERSION-RELEASE_wasm-threads" : {
      "type" : "swiftSDK",
      "variants" : [
        {
          "path" : "swift-$SWIFT_VERSION-RELEASE_wasm/wasm32-unknown-wasip1-threads/swift-sdk.json"
        }
      ],
      "version" : "0.0.1"
    }
  },
  "schemaVersion" : "1.0"
}
JSON
    echo "in: wasm32-unknown-wasip1-threads/ ($(du -sh "$THREADS_DIR" | cut -f1)) with its swift-sdk.json and toolset.json; info.json's three artifacts"
fi
declare -A STOCK_STATIC_BYTES MODULE_TRIPLE
# The SDK's minimum Android API is its swift-sdk.json's lowest triple, which
# rules_swift reads (and fails an app's NDK below): it must be the API the
# libraries here are compiled for, or the bundle claims a level it can't
# link at.
if [ "$PLATFORM" = android ]; then
    SDK_JSON="$PRUNED/$BUNDLE/swift-android/swift-sdk.json"
    lowest="$(grep -oE '"[a-z0-9_]+-unknown-linux-android[0-9]+"' "$SDK_JSON" | grep -oE '[0-9]+"$' | tr -d '"' | sort -n | head -1)"
    [ "$lowest" = "$API" ] || {
        echo "swift-sdk.json's lowest triple is API $lowest, but the libraries are compiled for API $API: drop its triples below $API, or build at $lowest" >&2
        exit 1
    }
    echo "minimum: Android API $API (swift-sdk.json's lowest triple, the libraries' target)"
fi
for arch in "${ARCHES[@]}"; do
    STATIC="$PRUNED/$BUNDLE/$(static_rel_of "$arch")"
    OS_DIR="$STATIC/$PLATFORM"
    [ -d "$OS_DIR" ] || { echo "unexpected layout: no $OS_DIR" >&2; exit 1; }
    STOCK_STATIC_BYTES[$arch]="$(du -sb "$OS_DIR" | cut -f1)"
    # The name a module's file for this architecture has in a .swiftmodule
    # directory (the triple without an API level, as the compiler normalizes
    # it): read from the stock Foundation's, which the build's replaces.
    # (The threads runtime has no Foundation: its standard library's.)
    reference=Foundation
    [ "$arch" != wasm32-threads ] || reference=Swift
    MODULE_TRIPLE[$arch]="$(basename "$(ls "$OS_DIR"/$reference.swiftmodule/*.swiftmodule | head -1)" .swiftmodule)"
    echo "-- $arch: modules are $OS_DIR/<module>.swiftmodule/${MODULE_TRIPLE[$arch]}.swiftmodule"
    # The threads runtime is built without corelibs' Foundation, XCTest and
    # swift-testing: nothing to take out.
    [ "$arch" != wasm32-threads ] || continue
    for m in "${CORELIBS_MODULES[@]}"; do
        [ -d "$OS_DIR/$m.swiftmodule" ] || { echo "the stock SDK has no $m.swiftmodule for $arch" >&2; exit 1; }
        rm -rf "$OS_DIR/$m.swiftmodule"
    done
    for l in "${CORELIBS_ARCHIVES[@]}"; do
        [ -f "$OS_DIR/lib$l.a" ] || { echo "the stock SDK has no lib$l.a for $arch" >&2; exit 1; }
        echo "  out: lib$l.a ($(human "$(size_of "$OS_DIR/lib$l.a")"))"
        rm -f "$OS_DIR/lib$l.a"
    done
    for f in "${CORELIBS_OTHER[@]}"; do
        [ -e "$OS_DIR/$f" ] || { echo "the stock SDK has no $f for $arch" >&2; exit 1; }
        rm -rf "${OS_DIR:?}/$f"
        echo "  out: $f"
    done
    # CoreFoundation's clang module; the C shims' is replaced by the build's.
    rm -rf "$STATIC/CoreFoundation" "$STATIC/_FoundationCShims"
    echo "  out: ${CORELIBS_MODULES[*]} (.swiftmodule), CoreFoundation/ and _FoundationCShims/ (clang modules)"
done
# Swift's C++ interop on wasm, which the stock bundle can't do:
# - its wasi-libc module map is one module, so under C++ an <inttypes.h> it
#   includes resolves to libc++'s wrapper, which includes back into it ("cyclic
#   dependency in module 'SwiftWASILibc'"). The patch makes it
#   [no_undeclared_includes], claims wasi-libc's unlisted headers as textual
#   ones of it, keeps <complex.h> (whose `complex` macro breaks libc++'s
#   <complex>) to C, and keeps libc++'s csignal off WASI, where <signal.h> is
#   an #error without -D_WASI_EMULATED_SIGNAL;
# - libswiftCxx.a is only beside the dynamic resources, not in swift_static,
#   where swift-sdk.json points (-lswiftCxx not found).
# The threads target's two maps are the same files as the stock target's and
# take the same patch at its own paths; the runtime's build put its
# libswiftCxx.a in place.
if [ "$PLATFORM" = wasi ] && [ $EXCEPTIONS = 1 ]; then
    # The single-threaded target's runtime, built above, laid over swift.org's:
    # its sysroot (wasi-libc, and libunwind, libc++abi and libc++ with
    # WebAssembly exceptions), its static stdlib (the same sources and
    # compiler as swift.org's, with libswiftCxx.a and the CxxStdlib overlay
    # beside it) and compiler-rt. What swift.org's has and the build doesn't
    # (swift-testing's static libraries, the embedded stdlib) stays.
    WASIP1_DIR="$PRUNED/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm/wasm32-unknown-wasip1"
    cp -a "$WASIP1_RUNTIME/WASI.sdk/." "$WASIP1_DIR/WASI.sdk/"
    cp -a "$WASIP1_RUNTIME/swift.xctoolchain/usr/lib/." "$WASIP1_DIR/swift.xctoolchain/usr/lib/"
    echo "  in: the wasm32-unknown-wasip1 runtime (C++ with exceptions, the CxxStdlib overlay)"
    # The stock target's toolset takes WebAssembly exceptions (the standard
    # exnref proposal, as its C++ runtimes now throw; libunwind at the link)
    # and emulated signals too, as the threads target's does: wasi-libc's <signal.h> is an #error without
    # _WASI_EMULATED_SIGNAL, so C and C++ that include it (<csignal>) build
    # with no flag of their own, and the link takes wasi-libc's signal()
    # and raise() (within the instance; no process signals). Foundation's
    # modules already ask for the library (-public-autolink-library).
    cat > "$PRUNED/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm/wasm32-unknown-wasip1/toolset.json" <<'JSON'
{
  "cCompiler" : {
    "extraCLIOptions" : [
      "-fwasm-exceptions", "-mllvm", "-wasm-use-legacy-eh=false", "-D_WASI_EMULATED_SIGNAL"
    ]
  },
  "cxxCompiler" : {
    "extraCLIOptions" : [
      "-fwasm-exceptions", "-mllvm", "-wasm-use-legacy-eh=false", "-D_WASI_EMULATED_SIGNAL"
    ]
  },
  "linker" : {
    "extraCLIOptions" : [
      "-lunwind", "-lwasi-emulated-signal"
    ]
  },
  "rootPath" : "swift.xctoolchain/usr/bin",
  "schemaVersion" : "1.0",
  "swiftCompiler" : {
    "extraCLIOptions" : [
      "-static-stdlib",
      "-Xllvm", "-wasm-enable-eh", "-Xllvm", "-wasm-use-legacy-eh=false"
    ]
  }
}
JSON
    echo "  in: the stock target's toolset with exceptions and emulated signals"
    # Swift's C++ interop on wasm (the wasi-libc module map's cycle with
    # libc++'s, csignal kept off WASI) comes fixed in both runtimes, built
    # from sources that carry the fixes (sdk/patches/swift/0006,
    # llvm-project/libcxx-csignal-wasi): checked, as is each runtime's
    # libswiftCxx.a and CxxStdlib overlay in its static resources.
    for arch in "${ARCHES[@]}"; do
        static="$PRUNED/$BUNDLE/$(static_rel_of "$arch")"
        sysroot="$PRUNED/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm/$([ "$arch" = wasm32-threads ] && echo wasm32-unknown-wasip1-threads || echo wasm32-unknown-wasip1)/WASI.sdk"
        grep -q no_undeclared_includes "$static/wasi/wasm32/wasi-libc.modulemap" ||
            { echo "the $arch runtime's wasi-libc.modulemap lacks the C++ interop fix" >&2; exit 1; }
        grep -A1 "module csignal" "$sysroot/include/c++/v1/module.modulemap" | grep -q 'requires !wasip1' ||
            { echo "the $arch runtime's libc++ module map lets csignal in" >&2; exit 1; }
        for lib in libswiftCxx.a libswiftCxxStdlib.a; do
            [ -f "$static/wasi/$lib" ] || { echo "the $arch runtime has no $lib in its static resources" >&2; exit 1; }
        done
        [ -d "$static/wasi/CxxStdlib.swiftmodule" ] || [ -f "$static/wasi/CxxStdlib.swiftmodule" ] ||
            { echo "the $arch runtime has no CxxStdlib.swiftmodule" >&2; exit 1; }
        echo "  in: the C++ interop module maps, libswiftCxx.a and the CxxStdlib overlay ($arch)"
    done
fi
if [ "$PLATFORM" = wasi ] && [ $EXCEPTIONS = 0 ]; then
    # swift.org's runtime for wasm32-unknown-wasip1, without exceptions: its
    # C++ interop fixed (the wasi-libc module map's cycle with libc++'s,
    # csignal kept off WASI) by the patch, and libswiftCxx.a put beside the
    # static stdlib. Its toolset takes emulated signals, as every wasm
    # target's does: wasi-libc's <signal.h> is an #error without
    # _WASI_EMULATED_SIGNAL, so C and C++ that include it (<csignal>) build
    # with no flag of their own, and the link takes wasi-libc's signal() and
    # raise() (within the instance; no process signals).
    patch -d "$PRUNED" -p1 --forward --no-backup-if-mismatch < "$REPO/sdk/patches/wasm-cxx-interop.patch"
    cat > "$PRUNED/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm/wasm32-unknown-wasip1/toolset.json" <<'JSON'
{
  "cCompiler" : {
    "extraCLIOptions" : [
      "-D_WASI_EMULATED_SIGNAL"
    ]
  },
  "cxxCompiler" : {
    "extraCLIOptions" : [
      "-D_WASI_EMULATED_SIGNAL"
    ]
  },
  "linker" : {
    "extraCLIOptions" : [
      "-lwasi-emulated-signal"
    ]
  },
  "rootPath" : "swift.xctoolchain/usr/bin",
  "schemaVersion" : "1.0",
  "swiftCompiler" : {
    "extraCLIOptions" : [
      "-static-stdlib"
    ]
  }
}
JSON
    echo "  in: the stock target's toolset with emulated signals"
    for arch in "${ARCHES[@]}"; do
        SWIFT_LIB="$PRUNED/$BUNDLE/$(static_rel_of "$arch")"
        DYNAMIC="${SWIFT_LIB%/swift_static}/swift/$PLATFORM"
        [ -f "$DYNAMIC/libswiftCxx.a" ] || { echo "the stock SDK has no libswiftCxx.a in $DYNAMIC" >&2; exit 1; }
        cp "$DYNAMIC/libswiftCxx.a" "$SWIFT_LIB/$PLATFORM/"
        echo "  in: libswiftCxx.a and the C++ interop module maps ($arch)"
    done
fi

# --- build, assemble ------------------------------------------------------------

rm -rf "$BUILD_SDKS"; mkdir -p "$BUILD_SDKS"
cp -a "$PRUNED/$BUNDLE" "$BUILD_SDKS/"
set_up "$BUILD_SDKS"

# Autolink entries are written when the importing module compiles: a client
# of Foundation records the libraries of the modules it can see, and
# FoundationEssentials' swift-collections and C shims, and Foundation's
# IsomerFoundation, are imported out of its sight. So, as swift.org's SDK
# does with _FoundationCollections, each helper's archive is folded into the
# archive a client does autolink. The helpers' own archives stay too, for a
# client that imports one by name (Isomer's hosts import IsomerFoundation):
# a member already loaded from one archive leaves its copy in the other
# unloaded.
fold_into() { # <static dir> <archive's module> <helpers' modules…>
    local dir=$1 name=$2 target="$1/lib$2.a" merged="$1/lib$2.merged.a" folded=() m; shift 2
    for m in "$@"; do [ ! -f "$dir/lib$m.a" ] || folded+=("$m"); done
    {
        echo "create $merged"
        echo "addlib $target"
        for m in "${folded[@]}"; do echo "addlib $dir/lib$m.a"; done
        echo save
        echo end
    } | "$BIN/llvm-ar" -M
    # llvm-ar's MRI script writes deterministic headers too; mv keeps the name.
    mv "$merged" "$target"
    echo "  lib$name.a carries ${folded[*]} ($(human "$(size_of "$target")"))"
}

declare -A NEW_STATIC_BYTES SWIFT_MODULES
for arch in "${ARCHES[@]}"; do
    TRIPLE="$(triple_of "$arch")"
    STATIC="$PRUNED/$BUNDLE/$(static_rel_of "$arch")"
    OS_DIR="$STATIC/$PLATFORM"

    step build "the family, -c release, for $TRIPLE"
    # A fresh scratch directory for each triple: SwiftPM keeps modules a
    # build made before, and a stale one would go into the SDK.
    # SwiftPM's native build system: Swift Build, the default, looks for a
    # whole NDK installed (its compilers, x86_64 Linux's), where the native
    # one takes the SDK's sysroot alone, and leaves each target's objects in
    # a directory of its own, which is what the SDK's archives are made from.
    # Each Swift module compiled whole into one object (-num-threads 0, in
    # Package.swift's ISOMER_SWIFT_SDK block and swift-collections' below:
    # release builds split it a file each): a static archive's member is
    # linked only when a symbol in it is wanted, and some of a module's files
    # define nothing a client names, a file of conformances alone
    # (Foundation's NSNumberBridging.swift, Swift's numbers bridging to
    # NSNumber for `as? Int`), which the runtime finds by its conformance
    # records. One object a module, so a module linked at all is linked
    # whole, as Bazel links a library built from source; --gc-sections still
    # drops what nothing reaches. (Not objects merged by `ld -r` afterwards:
    # wasm-ld's loses the retain flag of Swift's metadata, which the final
    # link then collects.)
    SCRATCH="$WORK/swiftpm/$TRIPLE$([ $I18N = 0 ] || echo -i18n)"
    rm -rf "$SCRATCH"
    for target in "${TARGETS[@]}"; do
        echo "-- $target"
        ISOMER_SWIFT_SDK=1 ISOMER_FOUNDATION_INTERNATIONALIZATION=$I18N ISOMER_DISPATCH=$DISPATCH SWIFTCI_USE_LOCAL_DEPS="$WORK/deps" \
            env "$(swiftpm_env "$arch")" "$BIN/swift" build --build-system native \
            --package-path "$PACKAGE" --scratch-path "$SCRATCH" \
            --swift-sdks-path "$BUILD_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" --static-swift-stdlib \
            -c release -debug-info-format none --target "$target"
    done
    # The target's products: the release directory that has Modules and
    # isn't the host's (the macros' and plugins' builds are the host's).
    PRODUCTS_DIR="$(find "$SCRATCH" -mindepth 3 -maxdepth 3 -type d -name Modules -path "*/release/Modules" |
        grep -E "/[^/]*(android|wasi)[^/]*/release/Modules$" | head -1 | xargs -r dirname)"
    [ -n "$PRODUCTS_DIR" ] && [ -d "$PRODUCTS_DIR/Modules" ] || { echo "no $TRIPLE build under $SCRATCH" >&2; exit 1; }
    echo "built in $PRODUCTS_DIR"

    step assemble "the family into $(static_rel_of "$arch")"
    # Every target the build compiled for the target: a directory of objects
    # each (one for a Swift module, -num-threads 0; a C target's, one
    # a source).
    modules=()
    for dir in "$PRODUCTS_DIR"/*.build; do
        module="$(basename "$dir" .build)"
        objects=("$dir"/*.o)
        [ -e "${objects[0]}" ] || continue
        # An archive per module, its members sorted and llvm-ar's
        # deterministic headers, so the same objects make the same archive.
        rm -f "$OS_DIR/lib$module.a"
        # (Object names have spaces: FoundationEssentials' sources' do.)
        mapfile -t objects < <(printf '%s\n' "${objects[@]}" | LC_ALL=C sort)
        # (The objects carry no module hash, which differs with the build's
        # paths: Package.swift's ISOMER_SWIFT_SDK block.)
        "$BIN/llvm-ar" crsD "$OS_DIR/lib$module.a" "${objects[@]}"
        if [ -f "$PRODUCTS_DIR/Modules/$module.swiftmodule" ]; then
            mkdir -p "$OS_DIR/$module.swiftmodule"
            cp "$PRODUCTS_DIR/Modules/$module.swiftmodule" "$OS_DIR/$module.swiftmodule/${MODULE_TRIPLE[$arch]}.swiftmodule"
            [ ! -f "$PRODUCTS_DIR/Modules/$module.swiftdoc" ] ||
                cp "$PRODUCTS_DIR/Modules/$module.swiftdoc" "$OS_DIR/$module.swiftmodule/${MODULE_TRIPLE[$arch]}.swiftdoc"
            modules+=("$module")
            echo "  in: $module.swiftmodule, lib$module.a ($(human "$(size_of "$OS_DIR/lib$module.a")"))"
        else
            echo "  in: lib$module.a ($(human "$(size_of "$OS_DIR/lib$module.a")")), C"
        fi
    done
    SWIFT_MODULES[$arch]="${modules[*]}"
    for m in "${REQUIRED_ARCHIVES[@]}"; do
        [ -f "$OS_DIR/lib$m.a" ] || { echo "the build made no lib$m.a for $arch" >&2; exit 1; }
    done

    # The C shims' clang module, as the stock SDK lays it out: this package's
    # include directory, its module map naming no library (the archive is
    # folded below), as swift.org's does. (CWasiThreadIdentity, Foundation's
    # other C module, is imported only by a threaded wasm build, which this
    # SDK isn't: its archive is folded, its headers not needed.)
    mkdir -p "$STATIC/_FoundationCShims"
    cp "$PACKAGE"/Sources/_FoundationCShims/include/* "$STATIC/_FoundationCShims/"
    echo "  in: _FoundationCShims/ (clang module: $(ls "$STATIC/_FoundationCShims" | wc -l) files)"
    # The threads target's Foundation imports CWasiThreadIdentity (Thread's
    # isMainThread), so its clients load that clang module too: its header
    # and a module map naming no library (the archive is folded below).
    if [ "$arch" = wasm32-threads ]; then
        mkdir -p "$STATIC/CWasiThreadIdentity"
        cp "$PACKAGE"/Isomer/Sources/CWasiThreadIdentity/identity.h "$STATIC/CWasiThreadIdentity/"
        printf 'module CWasiThreadIdentity {\n    header "identity.h"\n    export *\n}\n' > "$STATIC/CWasiThreadIdentity/module.modulemap"
        echo "  in: CWasiThreadIdentity/ (clang module)"
    fi

    fold_into "$OS_DIR" FoundationEssentials "${FOLD_INTO_ESSENTIALS[@]}"
    fold_into "$OS_DIR" Foundation "${FOLD_INTO_FOUNDATION[@]}"
    NEW_STATIC_BYTES[$arch]="$(du -sb "$OS_DIR" | cut -f1)"
done

# Swift's reverse C++ interop on wasm: a Swift module's generated header
# includes <swiftToCxx/_SwiftCxxInteroperability.h>, which it looks for on
# the include path, then relative to clang's resource directory
# (<resource dir>/include/../../../swift/swiftToCxx). A wasm build's clang
# takes its resource directory from this bundle
# (swift.xctoolchain/usr/lib/swift_static/clang), where swift.org's bundle
# has none of them, so the C++ fails ("expected '{'" after
# `namespace swift SWIFT_PRIVATE_ATTR`). They go beside it, in
# swift.xctoolchain/usr/lib/swift/swiftToCxx: the toolchain's own (the
# compiler that writes the header), 32 KB a target.
if [ "$PLATFORM" = wasi ]; then
    for xctoolchain in "$PRUNED/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm"/*/swift.xctoolchain; do
        [ -d "$TOOLCHAIN/usr/lib/swift/swiftToCxx" ] || { echo "the toolchain has no usr/lib/swift/swiftToCxx" >&2; exit 1; }
        mkdir -p "$xctoolchain/usr/lib/swift"
        rm -rf "$xctoolchain/usr/lib/swift/swiftToCxx"
        cp -a "$TOOLCHAIN/usr/lib/swift/swiftToCxx" "$xctoolchain/usr/lib/swift/"
        echo "in: $(basename "$(dirname "$xctoolchain")")/swift.xctoolchain/usr/lib/swift/swiftToCxx (the toolchain's C++ interop headers)"
    done
fi

# --- pack -----------------------------------------------------------------------

step pack
# Reproducible: entries sorted, no owners, and every time no later than the
# last commit to what goes into the bundle (the stock files keep their own,
# earlier ones): the package, Isomer's sources and this script. A commit to
# anything else (CI's workflow, sdk/check, the README) leaves the bundle,
# and its checksum, as they were.
EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$REPO" log -1 --format=%ct -- Package.swift Sources Isomer sdk/build.sh sdk/patches \
    sdk/check/Sources/sdk-check/ThreadsRuntime.swift sdk/check/Sources/sdk-check/ThreadsICU.swift 2>/dev/null || true)}"
[ -n "$EPOCH" ] || { echo "no commit time: set SOURCE_DATE_EPOCH" >&2; exit 1; }
ARCHIVE="$OUT/$ARCHIVE_NAME"
rm -f "$ARCHIVE" "$ARCHIVE.sha256"
tar --sort=name --format=gnu --owner=0 --group=0 --numeric-owner \
    --mtime="@$EPOCH" --clamp-mtime -C "$PRUNED" -cf - "$BUNDLE" | gzip -n > "$ARCHIVE.part"
mv "$ARCHIVE.part" "$ARCHIVE"
SHA256="$(sha256_of "$ARCHIVE")"
echo "$SHA256  $ARCHIVE_NAME" > "$ARCHIVE.sha256"

# --- check ----------------------------------------------------------------------

rm -rf "$CHECK_SDKS"; mkdir -p "$CHECK_SDKS"
tar -xzf "$ARCHIVE" -C "$CHECK_SDKS"
set_up "$CHECK_SDKS"
CLIENT="$WORK/client"
rm -rf "$CLIENT"; mkdir -p "$CLIENT/Sources/Client" "$CLIENT/Sources/Resilient"
cat > "$CLIENT/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Client",
    targets: [
        .executableTarget(
            name: "Client",
            swiftSettings: [.swiftLanguageMode(.v5)],
            // A wasm program needs isomer's 16 MiB stack (its AGENTS.md):
            // Swift's generic metadata code overruns wasm-ld's default.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-z", "-Xlinker", "stack-size=16777216"], .when(platforms: [.wasi]))]
        ),
        // A library built for distribution: resilient, internal imports by
        // default, `-library-level api`, where a public import of a module
        // built without library evolution is an error. Isomer's modules in
        // the SDK are resilient (Package.swift's ISOMER_SWIFT_SDK block).
        .target(
            name: "Resilient",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .enableUpcomingFeature("InternalImportsByDefault"),
                .unsafeFlags(["-enable-library-evolution", "-library-level", "api"]),
            ]
        ),
    ]
)
EOF
cat > "$CLIENT/Sources/Resilient/Resilient.swift" <<'EOF'
public import Combine
public import CoreGraphics
public import Foundation

public func inset(_ rect: CGRect, by amount: CGFloat) -> CGRect { rect.insetBy(dx: amount, dy: amount) }
public func urls() -> PassthroughSubject<URL, Never> { PassthroughSubject() }
EOF
cat > "$CLIENT/Sources/Client/main.swift" <<'EOF'
// Plain `import Foundation`, as any package's code: no dependency declared.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Combine
import os
import Dispatch

let json = try JSONSerialization.data(withJSONObject: ["n": 1], options: [.sortedKeys])
let subject = PassthroughSubject<Int, Never>()
let cancellable = subject.sink { print(String(format: "%05.2f", Double($0))) }
subject.send(3)
print(String(decoding: json, as: UTF8.self), CGRect(x: 0, y: 0, width: 2, height: 3).area)
print(String(reflecting: URLSession.self), URLSession(configuration: .default))
// Swift's numbers bridge to NSNumber (a conformance nothing names: the
// archives' objects are merged a module each so that it is linked).
let decoded = try JSONSerialization.jsonObject(with: Data(#"{"n":7}"#.utf8)) as! [String: Any]
print("bridged", decoded["n"] as? Int ?? -1)
_ = cancellable
// `import os` with no dependency declared: Logger, os_log, signposts and
// the lock, built, autolinked and run (to the disabled log, so the output
// compared below is the program's alone).
let counter = OSAllocatedUnfairLock(initialState: 1)
counter.withLock { $0 += 1 }
Logger(.disabled).debug("logger \(counter.withLock { $0 })")
os_log("os_log %{public}d", log: .disabled, type: .debug, 2)
_ = OSSignposter(logHandle: .disabled).withIntervalSignpost("check") { counter.withLock { $0 } }
// Dispatch, as an app uses it: Android's libdispatch, wasm's Isomer's over
// the event loop (a serial queue's items in order, a group's notify, a
// semaphore that waits with a timeout, the main queue after a delay).
final class Steps: @unchecked Sendable { var list: [String] = [] }
let dispatched: String = await withCheckedContinuation { done in
    let steps = Steps()
    let serial = DispatchQueue(label: "check.serial")
    let group = DispatchGroup()
    for n in 1...3 { serial.async(group: group) { steps.list.append("s\(n)") } }
    group.notify(queue: .main) {
        let semaphore = DispatchSemaphore(value: 1)
        let took = semaphore.wait(timeout: .now()) == .success
        let again = semaphore.wait(timeout: .now() + .milliseconds(1)) == .success
        // (Back to its starting value: libdispatch traps on one freed below it.)
        semaphore.signal()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) {
            steps.list.append("after")
            done.resume(returning: "dispatch \(steps.list.joined(separator: " ")) \(took) \(again)")
        }
    }
}
print(dispatched)
extension CGRect { var area: CGFloat { width * height } }
EOF
# What the client prints, where it can be run (wasm, under WasmKit): the
# first two lines (the third is URLSession's description), the fourth, the
# fifth (Dispatch's), and with -i18n the two after it.
EXPECTED_OUTPUT='03.00
{"n":1} 6.0'
EXPECTED_BRIDGED='bridged 7'
EXPECTED_DISPATCH='dispatch s1 s2 s3 after true false'
EXPECTED_I18N_OUTPUT=""
# The -i18n variant's client also formats a date and a number in other
# locales, through `import Foundation` alone: FoundationInternationalization
# and ICU's data are there.
if [ $I18N = 1 ]; then
    cat >> "$CLIENT/Sources/Client/main.swift" <<'EOF'
let epoch = Date(timeIntervalSince1970: 0)
print(epoch.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "fr_FR"), timeZone: TimeZone(identifier: "UTC")!)))
print(1234567.formatted(.number.locale(Locale(identifier: "de_DE"))))
EOF
    EXPECTED_I18N_OUTPUT='1 janvier 1970
1.234.567'
fi

for arch in "${ARCHES[@]}"; do
    TRIPLE="$(triple_of "$arch")"
    # What runs a wasm program: the toolchain's WasmKit, or for the threads
    # target WasmKit 0.5.0 with WASI Threads (a shared memory, imported).
    if [ "$arch" = wasm32-threads ]; then RUN_WASM=("$WASMKIT" run --wasi-threads); else RUN_WASM=("$BIN/wasmkit" run); fi
    step check "a client built and linked against the new bundle, for $TRIPLE"
    rm -rf "$CLIENT/.build"
    env "$(swiftpm_env "$arch")" "$BIN/swift" build --build-system native --package-path "$CLIENT" --scratch-path "$CLIENT/.build" \
        --swift-sdks-path "$CHECK_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" --static-swift-stdlib -c release
    # Android's program is Client; wasm's Client.wasm.
    CLIENT_BIN="$(find "$CLIENT/.build" \( -name Client -o -name Client.wasm \) -type f -path "*/release/*" -print -quit)"
    [ -n "$CLIENT_BIN" ] && [ -f "$CLIENT_BIN" ] || { echo "the client did not link" >&2; exit 1; }
    CLIENT_DIR="$(dirname "$CLIENT_BIN")"
    autolinks="$(for o in "$CLIENT_DIR"/Client.build/*.o; do autolinks_of "$o"; done | grep . | LC_ALL=C sort -u | tr '\n' ' ')"
    echo "the client's object autolinks: $autolinks"
    # A linked wasm program's symbols are its name section's (wasm-ld keeps
    # it unless told to strip): llvm-nm reads them as an ELF program's.
    syms="$("$BIN/llvm-nm" --defined-only -j "$CLIENT_BIN")"
    count() { printf '%s\n' "$syms" | grep -cE "$1" || true; }
    corelibs_c="$(count '^(CFRelease|CFRetain|__CFInitialize|_CFRuntimeCreateInstance|_CFURLSession[A-Za-z0-9_]*|_CFXML[A-Za-z0-9_]*|curl_easy_init|xmlInitParser|SSL_new)$')"
    corelibs_net="$(count '20FoundationNetworking10URLSessionC')"
    stock_collections="$(count '22_FoundationCollections')"
    isomer_urlsession="$(count '^\$s10Foundation10URLSessionC')"
    isomer_foundation="$(count '16IsomerFoundation')"
    essentials="$(count '^\$s20FoundationEssentials')"
    echo "the client: $(human "$(size_of "$CLIENT_BIN")"), $(printf '%s\n' "$syms" | grep -c .) symbols;" \
        "Foundation.URLSession (Isomer's) $isomer_urlsession symbols, IsomerFoundation $isomer_foundation," \
        "FoundationEssentials $essentials; corelibs C $corelibs_c, corelibs FoundationNetworking.URLSession $corelibs_net," \
        "the stock _FoundationCollections $stock_collections"
    bad=""
    for l in Foundation FoundationNetworking FoundationEssentials CoreGraphics Combine OSLog os; do
        [[ " $autolinks " == *" -l$l "* ]] || bad="$bad no -l$l autolinked;"
    done
    for l in CoreFoundation _FoundationCollections FoundationXML curl xml2 ssl crypto; do
        [[ " $autolinks " != *" -l$l "* ]] || bad="$bad -l$l autolinked;"
    done
    # FoundationInternationalization and ICU: in the -i18n variant's every
    # client, in no plain one's.
    for l in FoundationInternationalization IsomerFoundationInternationalization _FoundationICU; do
        if [ $I18N = 1 ]; then [[ " $autolinks " == *" -l$l "* ]] || bad="$bad no -l$l autolinked;"
        else [[ " $autolinks " != *" -l$l "* ]] || bad="$bad -l$l autolinked;"; fi
    done
    [ "$corelibs_c$corelibs_net$stock_collections" = 000 ] || bad="$bad corelibs symbols linked;"
    [ "$isomer_urlsession" -gt 0 ] && [ "$isomer_foundation" -gt 0 ] && [ "$essentials" -gt 0 ] || bad="$bad Isomer's Foundation not linked;"
    if [ "$PLATFORM" = wasi ]; then
        # WASI's emulated getpid, signal and mman come by autolink, as
        # swift-foundation's CMake build makes the stock SDK's
        # FoundationEssentials ask for them (Package.swift's ISOMER_SWIFT_SDK
        # does the same here), and the program runs.
        # Isomer's Dispatch, autolinked by `import Dispatch`.
        for l in wasi-emulated-getpid wasi-emulated-signal wasi-emulated-mman Dispatch; do
            [[ " $autolinks " == *" -l$l "* ]] || bad="$bad no -l$l autolinked;"
        done
        output="$("${RUN_WASM[@]}" "$CLIENT_BIN" 2>&1)" || bad="$bad the program failed under WasmKit;"
        echo "the client under WasmKit:"; printf '%s\n' "$output" | sed 's/^/  | /'
        [ "$(printf '%s\n' "$output" | head -2)" = "$EXPECTED_OUTPUT" ] || bad="$bad the program printed something else;"
        [ "$(printf '%s\n' "$output" | sed -n 4p)" = "$EXPECTED_BRIDGED" ] ||
            bad="$bad the program's numbers didn't bridge to NSNumber;"
        [ "$(printf '%s\n' "$output" | sed -n 5p)" = "$EXPECTED_DISPATCH" ] ||
            bad="$bad the program's Dispatch queues ran otherwise;"
        [ $I18N = 0 ] || [ "$(printf '%s\n' "$output" | sed -n 6,7p)" = "$EXPECTED_I18N_OUTPUT" ] ||
            bad="$bad the program formatted its date or number otherwise;"
        # swift-testing beside this Foundation (not on the threads target,
        # whose runtime has no swift-testing): `import Testing` with
        # `import Foundation` loads no overlay (above), and libTesting.a's
        # FoundationEssentials symbols are this one's. Its runner is called
        # as SwiftPM's test product calls it (SwiftPM's own test build
        # wants XCTest, which this SDK hasn't).
        TESTING="$WORK/testing-client"
        if [ "$arch" = wasm32-threads ]; then echo "swift-testing: not in the threads runtime, not checked"; else
        rm -rf "$TESTING"; mkdir -p "$TESTING/Sources/Runner"
        cat > "$TESTING/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Runner",
    targets: [
        .executableTarget(
            name: "Runner",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-z", "-Xlinker", "stack-size=16777216"])]
        ),
    ]
)
EOF
        cat > "$TESTING/Sources/Runner/main.swift" <<'EOF'
import Testing
import Foundation

@Test func data() { #expect(Data([1, 2, 3]).count == 3) }
@Test func json() throws {
    #expect(String(decoding: try JSONEncoder().encode(["a": 1]), as: UTF8.self) == #"{"a":1}"#)
}
let status: CInt = await Testing.__swiftPMEntryPoint(passing: nil)
exit(status)
EOF
        env "$(swiftpm_env "$arch")" "$BIN/swift" build --build-system native --package-path "$TESTING" --scratch-path "$TESTING/.build" \
            --swift-sdks-path "$CHECK_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" -c release
        RUNNER="$(find "$TESTING/.build" -name Runner.wasm -type f -path "*/release/*" -print -quit)"
        if [ -z "$RUNNER" ]; then bad="$bad the swift-testing runner did not link;"
        else
            output="$("$BIN/wasmkit" run "$RUNNER" 2>&1)" || bad="$bad swift-testing's tests failed under WasmKit;"
            echo "swift-testing under WasmKit:"; printf '%s\n' "$output" | sed 's/^/  | /'
            [[ "$output" == *"with 2 tests"*" passed"* ]] || bad="$bad swift-testing didn't find and pass both tests;"
        fi
        # Isomer's Foundation's own tests (Isomer/Tests/FoundationTests:
        # its formatters and string searches), against this bundle's Foundation, with or without
        # FoundationInternationalization, as an app's tests would build them.
        FOUNDATION_TESTS="$WORK/foundation-tests"
        rm -rf "$FOUNDATION_TESTS"; mkdir -p "$FOUNDATION_TESTS/Sources/Runner"
        cp "$TESTING/Package.swift" "$FOUNDATION_TESTS/Package.swift"
        cp "$REPO"/Isomer/Tests/FoundationTests/*.swift "$FOUNDATION_TESTS/Sources/Runner/"
        cat > "$FOUNDATION_TESTS/Sources/Runner/main.swift" <<'EOF'
import Testing
import Foundation

let status: CInt = await Testing.__swiftPMEntryPoint(passing: nil)
exit(status)
EOF
        env "$(swiftpm_env "$arch")" "$BIN/swift" build --build-system native --package-path "$FOUNDATION_TESTS" \
            --scratch-path "$FOUNDATION_TESTS/.build" --swift-sdks-path "$CHECK_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" -c release
        RUNNER="$(find "$FOUNDATION_TESTS/.build" -name Runner.wasm -type f -path "*/release/*" -print -quit)"
        if [ -z "$RUNNER" ]; then bad="$bad Foundation's tests did not link;"
        else
            output="$("$BIN/wasmkit" run "$RUNNER" 2>&1)" || bad="$bad Foundation's tests failed under WasmKit;"
            echo "Foundation's tests under WasmKit:"; printf '%s\n' "$output" | sed 's/^/  | /'
            [[ "$output" == *"Test run with "*" passed after"* ]] || bad="$bad Foundation's tests didn't pass;"
        fi
        fi
        # Swift's C++ interop: a C++ target whose header takes the C
        # library through libc++ (<inttypes.h>, <string>), imported with
        # the C++ standard library and its Swift overlay (String and
        # std.string) and Foundation, and run: C++ that throws and catches,
        # and <signal.h>.
        CXX="$WORK/cxx-client"
        rm -rf "$CXX"; mkdir -p "$CXX/Sources/Tiny/include" "$CXX/Sources/CxxClient"
        cat > "$CXX/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CxxClient",
    targets: [
        .target(name: "Tiny"),
        .executableTarget(
            name: "CxxClient",
            dependencies: ["Tiny"],
            swiftSettings: [.swiftLanguageMode(.v5), .interoperabilityMode(.Cxx)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-z", "-Xlinker", "stack-size=16777216"])]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
EOF
        cat > "$CXX/Sources/Tiny/include/Tiny.h" <<'EOF'
#pragma once
#include <inttypes.h>
#include <string>

namespace tiny {
inline int64_t twice(int64_t x) { return 2 * x; }
std::string greeting(const char *name);
int signalsWork();
int caught();
}
EOF
        cat > "$CXX/Sources/Tiny/Tiny.cpp" <<'EOF'
#include "Tiny.h"
#include <signal.h>
#include <stdexcept>

std::string tiny::greeting(const char *name) { return std::string("hello, ") + name; }
// <signal.h> builds with the toolset's _WASI_EMULATED_SIGNAL, and signal()
// links (wasi-libc's emulation).
int tiny::signalsWork() { return signal(SIGUSR1, SIG_IGN) == SIG_ERR ? 0 : 1; }
EOF
        # With exceptions: a throw caught within C++ (the runtimes' WebAssembly
        # exceptions, libc++abi and libunwind, and the toolset's
        # -fwasm-exceptions). Without, C++ that throws doesn't build.
        if [ $EXCEPTIONS = 1 ]; then cat >> "$CXX/Sources/Tiny/Tiny.cpp" <<'EOF'
int tiny::caught() {
    try { throw std::runtime_error("thrown"); }
    catch (const std::exception &error) { return std::string(error.what()) == "thrown" ? 1 : 2; }
    return 0;
}
EOF
        else cat >> "$CXX/Sources/Tiny/Tiny.cpp" <<'EOF'
int tiny::caught() { return 1; }
EOF
        fi
        if [ $EXCEPTIONS = 1 ]; then cat > "$CXX/Sources/CxxClient/main.swift" <<'EOF'
import CxxStdlib
import Foundation
import Tiny

// The C++ standard library's overlay: std.string to String and back.
let greeting = tiny.greeting("wasm")
let back = std.string("round trip")
print("cxx:", tiny.twice(21), greeting.size(), URL(string: "https://isomer.dev/a")?.host ?? "-", "signals", tiny.signalsWork(),
      "caught", tiny.caught(), "string", String(greeting), String(back))
EOF
        CXX_EXPECTED="cxx: 42 11 isomer.dev signals 1 caught 1 string hello, wasm round trip"
        else cat > "$CXX/Sources/CxxClient/main.swift" <<'EOF'
import CxxStdlib
import Foundation
import Tiny

// swift.org's runtime has no CxxStdlib Swift overlay (no String <-> std.string),
// and c_str()'s pointer into the string isn't imported: its size stands for it.
let greeting = tiny.greeting("wasm")
print("cxx:", tiny.twice(21), greeting.size(), URL(string: "https://isomer.dev/a")?.host ?? "-", "signals", tiny.signalsWork())
EOF
        CXX_EXPECTED="cxx: 42 11 isomer.dev signals 1"
        fi
        env "$(swiftpm_env "$arch")" "$BIN/swift" build --build-system native --package-path "$CXX" --scratch-path "$CXX/.build" \
            --swift-sdks-path "$CHECK_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" -c release
        CXX_BIN="$(find "$CXX/.build" -name CxxClient.wasm -type f -path "*/release/*" -print -quit)"
        if [ -z "$CXX_BIN" ]; then bad="$bad the C++ interop client did not link;"
        else
            output="$("${RUN_WASM[@]}" "$CXX_BIN" 2>&1)" || bad="$bad the C++ interop client failed under WasmKit;"
            echo "C++ interop under WasmKit:"; printf '%s\n' "$output" | sed 's/^/  | /'
            [[ "$output" == *"$CXX_EXPECTED"* ]] ||
                bad="$bad the C++ interop client printed otherwise;"
        fi
        # A download task: its body written to a file through the transport's
        # `download` (here the default, `send` then the file), over a
        # transport the client installs as a host does. Then a body read as
        # it arrives (the transport's `stream`, in parts): by line through
        # `bytes(from:)`, and by a data delegate on the main queue, whose
        # session then reports itself invalid; and `bytes(from:)` over a
        # transport that can only `send` (the default `stream`, one part).
        DOWNLOAD="$WORK/download-client"
        rm -rf "$DOWNLOAD"; mkdir -p "$DOWNLOAD/Sources/DownloadClient"
        cat > "$DOWNLOAD/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DownloadClient",
    targets: [
        .executableTarget(
            name: "DownloadClient",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-z", "-Xlinker", "stack-size=16777216"])]
        ),
    ]
)
EOF
        cat > "$DOWNLOAD/Sources/DownloadClient/main.swift" <<'EOF'
import Foundation
import IsomerFoundation

struct Answering: HTTPTransport {
    func send(_ request: HTTPTransportRequest) async throws -> HTTPTransportResponse {
        HTTPTransportResponse(
            statusCode: 200, headerFields: [(name: "Content-Type", value: "text/plain")],
            body: Data("body of \(request.url.path)".utf8), url: request.url)
    }
}

IsomerNetwork.http = Answering()
let (file, response) = try await URLSession.shared.download(from: URL(string: "https://isomer.dev/a")!)
let status = (response as? HTTPURLResponse)?.statusCode ?? -1
print("download:", status, try String(contentsOf: file, encoding: .utf8))
try FileManager.default.removeItem(at: file)

final class Parts: HTTPTransportBody, @unchecked Sendable {
    private var parts: [Data]
    init(_ parts: [String]) { self.parts = parts.map { Data($0.utf8) } }
    func next() async throws -> Data? { parts.isEmpty ? nil : parts.removeFirst() }
    func cancel() { parts = [] }
}

struct Streaming: HTTPTransport {
    func send(_ request: HTTPTransportRequest) async throws -> HTTPTransportResponse {
        throw NetworkTransportError(.unknown, message: "streamed only")
    }
    func stream(_ request: HTTPTransportRequest) async throws -> (response: HTTPTransportResponse, body: any HTTPTransportBody) {
        (HTTPTransportResponse(statusCode: 200, headerFields: [], body: Data(), url: request.url),
         Parts(["data: a\n", "\ndata: b\r", "\n\nlast"]))
    }
}

IsomerNetwork.http = Streaming()
let events = URL(string: "https://isomer.dev/events")!
let (bytes, head) = try await URLSession.shared.bytes(from: events)
var lines: [String] = []
for try await line in bytes.lines { lines.append(line) }
print("lines:", (head as? HTTPURLResponse)?.statusCode ?? -1, lines.joined(separator: "|"))

final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var events: [String] = []
    var done: CheckedContinuation<Void, Never>?
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        events.append("response")
        return .allow
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        events.append("\(data.count)")
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        events.append(error == nil ? "complete" : "failed")
    }
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        events.append("invalid")
        done?.resume()
    }
}
let collector = Collector()
let session = URLSession(configuration: .default, delegate: collector, delegateQueue: .main)
await withCheckedContinuation { continuation in
    collector.done = continuation
    session.dataTask(with: events).resume()
    session.finishTasksAndInvalidate()
}
print("delegate:", collector.events.joined(separator: " "))

IsomerNetwork.http = Answering()
let (whole, _) = try await URLSession.shared.bytes(from: URL(string: "https://isomer.dev/whole")!)
var text = ""
for try await character in whole.characters { text.append(character) }
print("whole:", text)
EOF
        env "$(swiftpm_env "$arch")" "$BIN/swift" build --build-system native --package-path "$DOWNLOAD" --scratch-path "$DOWNLOAD/.build" \
            --swift-sdks-path "$CHECK_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" -c release
        DOWNLOAD_BIN="$(find "$DOWNLOAD/.build" -name DownloadClient.wasm -type f -path "*/release/*" -print -quit)"
        if [ -z "$DOWNLOAD_BIN" ]; then bad="$bad the download client did not link;"
        else
            # The guest's /tmp, where the download's file goes (swift-foundation's
            # temporary directory on WASI). WasmKit's CLI grants a directory
            # at its own path only, so it is the job's /tmp; the client
            # removes its file.
            output="$("${RUN_WASM[@]}" --dir /tmp "$DOWNLOAD_BIN" 2>&1)" \
                || bad="$bad the download client failed under WasmKit;"
            echo "A download task under WasmKit:"; printf '%s\n' "$output" | sed 's/^/  | /'
            [[ "$output" == *"download: 200 body of /a"* ]] || bad="$bad the download client printed otherwise;"
            [[ "$output" == *"lines: 200 data: a|data: b|last"* ]] || bad="$bad bytes(from:).lines read otherwise;"
            [[ "$output" == *"delegate: response 8 9 6 complete invalid"* ]] ||
                bad="$bad the data delegate was told otherwise;"
            [[ "$output" == *"whole: body of /whole"* ]] || bad="$bad bytes(from:) over send alone read otherwise;"
        fi
    fi
    [ -z "$bad" ] || { echo "FAIL ($TRIPLE):$bad" >&2; exit 1; }
    echo "PASS ($TRIPLE): one Foundation, Isomer's"

    # The threads target's own: a TaskGroup over threads (with Foundation on
    # each) and C++ exceptions across std::threads, SwiftPM packages built
    # with the bundle's toolset and run with WASI Threads (sdk-check
    # threads-clients).
    if [ "$arch" = wasm32-threads ]; then
        # (-i18n: also ICU's formatting on four threads at once.)
        i18n_flag=()
        [ $I18N = 0 ] || i18n_flag=(--i18n)
        "$SDK_CHECK" threads-clients --bin "$BIN" --swift-sdks-path "$CHECK_SDKS" --swift-sdk "$(swift_sdk_of "$arch")" \
            --target "$TRIPLE" --wasmkit "$WASMKIT" --work "$WORK/threads-clients" "${i18n_flag[@]}"
    fi

    # sdk-check (sdk/check): autolink, pairing and undefined, over every
    # Swift module the build made, against the platform's libraries at the
    # SDK's minimum. What a final link supplies itself is allowed: section
    # bounds (__start_/__stop_), the DSO handle, and on wasm the linker's
    # globals and WASI's imports, which the host provides.
    RESOURCES="$CHECK_SDKS/$BUNDLE/$(static_rel_of "$arch")"
    check_args=(--bin "$BIN" --target "$TRIPLE" --resource-dir "$RESOURCES" --archives "$RESOURCES/$PLATFORM")
    resolve_args=(--allow __dso_handle --allow-prefix __start_ --allow-prefix __stop_)
    case "$PLATFORM" in
        android)
            case "$arch" in
                aarch64) ndk_triple=aarch64-linux-android; rt_arch=aarch64 ;;
                x86_64) ndk_triple=x86_64-linux-android; rt_arch=x86_64 ;;
                armv7) ndk_triple=arm-linux-androideabi; rt_arch=arm ;;
            esac
            NDK_PREBUILT="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
            NDK_LIB="$NDK_PREBUILT/sysroot/usr/lib/$ndk_triple"
            CLANG_LIB="$(ls -d "$NDK_PREBUILT"/lib/clang/*/lib/linux | head -1)"
            check_args+=(--sdk "$CHECK_SDKS/$BUNDLE/swift-android/ndk-sysroot")
            # libc, libm, libdl, liblog and the rest at the SDK's API (the
            # stubs an app's link at that API reads), the NDK's static C++
            # runtime, compiler-rt's builtins and the unwinder.
            resolve_args+=(--resolve-against "$NDK_LIB/$API" --resolve-against "$NDK_LIB/libc++_static.a"
                --resolve-against "$NDK_LIB/libc++abi.a" --resolve-against "$CLANG_LIB/libclang_rt.builtins-$rt_arch-android.a"
                --resolve-against "$CLANG_LIB/$rt_arch/libunwind.a")
            library_dirs=(--library-dir "$NDK_LIB/$API" --library-dir "$NDK_LIB")
            ;;
        wasi)
            WASI_SDK="$CHECK_SDKS/$BUNDLE/swift-$SWIFT_VERSION-RELEASE_wasm/$TRIPLE/WASI.sdk"
            WASI_LIB="$WASI_SDK/lib/$(clang_triple_of "$arch")"
            check_args+=(--sdk "$WASI_SDK")
            resolve_args+=(--resolve-against "$WASI_LIB"
                --resolve-against "$RESOURCES/clang/lib/wasip1/libclang_rt.builtins-wasm32.a"
                --allow-prefix __imported_wasi_ --allow __main_argc_argv)
            for g in __stack_pointer __heap_base __heap_end __data_end __global_base __memory_base __table_base \
                __tls_base __tls_size __tls_align __indirect_function_table; do resolve_args+=(--allow "$g"); done
            library_dirs=(--library-dir "$WASI_LIB")
            ;;
    esac
    module_args=()
    for m in ${SWIFT_MODULES[$arch]}; do module_args+=(--module "$m"); done
    "$SDK_CHECK" undefined "${check_args[@]}" "${resolve_args[@]}"
    "$SDK_CHECK" autolink "${check_args[@]}" "${module_args[@]}" "${library_dirs[@]}"
    "$SDK_CHECK" pairing "${check_args[@]}" "${resolve_args[@]}" "${module_args[@]}"
done

# --- the result -------------------------------------------------------------------

step done
for arch in "${ARCHES[@]}"; do
    rel="$(static_rel_of "$arch")"
    echo "$(triple_of "$arch"): Swift modules in ${rel##*/}/$PLATFORM: ${SWIFT_MODULES[$arch]}"
    echo "  ${rel##*/}/$PLATFORM: $(human "${STOCK_STATIC_BYTES[$arch]}") stock, $(human "${NEW_STATIC_BYTES[$arch]}") now"
done
echo "variant: $([ $I18N = 1 ] && echo "-i18n (FoundationInternationalization and ICU)" || echo "plain (no ICU)")"
echo "stock: $BUNDLE.tar.gz $(human "$(size_of "$DOWNLOADS/$BUNDLE.tar.gz")") ($(size_of "$DOWNLOADS/$BUNDLE.tar.gz") bytes) sha256 $SDK_SHA256"
echo "built: $ARCHIVE"
echo "       $(human "$(size_of "$ARCHIVE")") ($(size_of "$ARCHIVE") bytes) sha256 $SHA256"

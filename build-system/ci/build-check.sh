#!/bin/bash
# Compiles the app on a hosted Mac (GitHub Actions, Codemagic) to check that this checkout builds. It signs with the
# repository's fake certificates, so the .ipa installs on no device; nothing here publishes it.
# Usage: build-system/ci/build-check.sh <bazel disk cache directory>   (from the repository root)
set -euo pipefail
CACHE_DIR="${1:?usage: build-check.sh <bazel disk cache directory>}"
mkdir -p "$CACHE_DIR"

echo "== machine"
sw_vers; xcodebuild -version; df -h .
echo "cpu: $(sysctl -n hw.ncpu), memory: $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"

# Xcode ships without the Metal compiler and downloads it as a component; Codemagic's image does not have it. There the
# plain download ends well but Xcode still does not find the compiler: exporting the component and importing it does.
have_metal() { xcrun -k; xcrun -sdk iphoneos metal --version; }
if ! have_metal; then
    xcodebuild -downloadComponent MetalToolchain | tail -1
    if ! have_metal; then
        METAL_EXPORT="$(mktemp -d)"
        xcodebuild -deleteComponent MetalToolchain || true
        xcodebuild -downloadComponent MetalToolchain -exportPath "$METAL_EXPORT" | tail -1
        ls "$METAL_EXPORT"
        xcodebuild -importComponent MetalToolchain -importPath "$(find "$METAL_EXPORT" -maxdepth 1 -name '*.exportedBundle' | head -1)"
        rm -rf "$METAL_EXPORT"
        have_metal || { xcodebuild -showComponent MetalToolchain; mount | grep -i metal; exit 1; }
    fi
fi

# td's CMake uses ccache wherever it finds one, Homebrew's folder included, but runs it by name inside a bazel action whose
# PATH does not hold that folder. Hidden only on a hosted machine, which is thrown away.
if [ "${CI:-}" = true ] && command -v brew >/dev/null && [ -e "$(brew --prefix)/bin/ccache" ]; then
    brew unlink ccache
fi

echo "== submodules"
git submodule init
# .gitmodules names tgcalls as ../tgcalls.git, which in a fork points to a repository that does not exist.
git config submodule.submodules/TgVoipWebrtc/tgcalls.url https://github.com/TelegramMessenger/tgcalls.git
# --force: Codemagic's own submodule clone stops at tgcalls and leaves some submodules cloned but not checked out, which
# a plain update takes for up to date when their HEAD is the pinned commit.
git submodule update --force --recursive --depth 1 --jobs 4

echo "== build"
CODESIGNING_DIR="$(mktemp -d)/fake-codesigning"
python3 build-system/ci/refresh-fake-profiles.py "$CODESIGNING_DIR"
python3 build-system/Make/ImportCertificates.py --path "$CODESIGNING_DIR/certs"
START=$(date +%s)
STATUS=0
python3 -u build-system/Make/Make.py \
    --cacheDir="$CACHE_DIR" \
    build \
    --configurationPath=build-system/appstore-configuration.json \
    --codesigningInformationPath="$CODESIGNING_DIR" \
    --configuration="${BUILD_CONFIGURATION:-release_arm64}" \
    --buildNumber=100001 || STATUS=$?

echo "== result"
echo "exit status: $STATUS, build time: $(( ($(date +%s) - START) / 60 )) minutes"
ls -lhL bazel-bin/Telegram/Telegram.ipa || true
du -sh "$CACHE_DIR"; df -h .
exit $STATUS

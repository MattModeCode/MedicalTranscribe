#!/bin/bash
# Builds sherpa-onnx (universal static library) from a pinned commit and wraps it as an xcframework.
# Pinned to a commit because Nemotron 3 speaker detection is not in a numbered release yet.
set -euo pipefail
cd "$(dirname "$0")/.."
COMMIT=1ed6d36b168008f1b3b4433040dee72aa0cf73bc
OUT="$PWD/Vendor/SherpaOnnx.xcframework"
[ -d "$OUT" ] && { echo "$OUT already present"; exit 0; }
command -v cmake >/dev/null || { echo "cmake is required: brew install cmake" >&2; exit 1; }

# The build system cannot handle spaces in paths, so it runs in a temporary folder.
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
git init -q "$TMP/src"
git -C "$TMP/src" fetch -q --depth 1 https://github.com/k2-fsa/sherpa-onnx.git "$COMMIT"
git -C "$TMP/src" checkout -q FETCH_HEAD

cmake -S "$TMP/src" -B "$TMP/build" -Wno-dev \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$TMP/install" \
  -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DBUILD_SHARED_LIBS=OFF -DSHERPA_ONNX_ENABLE_C_API=ON -DSHERPA_ONNX_ENABLE_TTS=OFF \
  -DSHERPA_ONNX_ENABLE_BINARY=OFF -DSHERPA_ONNX_ENABLE_PORTAUDIO=OFF -DSHERPA_ONNX_ENABLE_WEBSOCKET=OFF \
  -DSHERPA_ONNX_ENABLE_PYTHON=OFF -DSHERPA_ONNX_ENABLE_TESTS=OFF -DSHERPA_ONNX_ENABLE_CHECK=OFF \
  -DSHERPA_ONNX_ENABLE_JNI=OFF -DSHERPA_ONNX_BUILD_C_API_EXAMPLES=OFF > "$TMP/cmake.log" || { tail -30 "$TMP/cmake.log"; exit 1; }
cmake --build "$TMP/build" --target install -j "$(($(sysctl -n hw.ncpu) * 2 / 3))" > "$TMP/build.log" 2>&1 || { tail -30 "$TMP/build.log"; exit 1; }

mkdir "$TMP/include"
cp "$TMP/install/include/sherpa-onnx/c-api/c-api.h" "$TMP/include/"
printf 'module SherpaOnnx {\n  header "c-api.h"\n  link "c++"\n  export *\n}\n' > "$TMP/include/module.modulemap"
find "$TMP/install/lib" -name '*.a' ! -name '*cxx-api*' -print0 \
  | xargs -0 libtool -static -no_warning_for_no_symbols -o "$TMP/libSherpaOnnx.a"
mkdir -p Vendor
xcodebuild -create-xcframework -library "$TMP/libSherpaOnnx.a" -headers "$TMP/include" -output "$OUT"

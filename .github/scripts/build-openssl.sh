#!/bin/bash
# Builds the libraries of the app that use OpenSSL, so that all of them get the same, supported
# version. Needs macOS with Xcode. Usage: build-openssl.sh <work directory> <output zip>
set -euo pipefail

OPENSSL_VERSION=3.5.10 # long-term support until April 2030, same version as in Node.js 24
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
LIBSSH2_VERSION=1.11.1
LIBSSH2_SHA256=d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7
# Newer versions of libgit2 change the API that SwiftGit2 uses.
LIBGIT2_VERSION=1.3.1
LIBGIT2_SHA256=a2a0a90d577f1771ba9f7e98042865c3f6386c896eeefa846c3fc0c37ce7c6e0
NMSSH_COMMIT=68d4728ba2e284c587fa62bbfb349b5d43a05109      # 2.3.1-p5
CURL_COMMIT=d687d2cebdaa71967b3c12bebc8b1858984a6b43       # ios_system 3.0.6 with curl 8.1.2
SSH_COMMIT=66097c0b0d50fd298d89c812e741ed324231a9db        # ios_system 2.7.0, whose ssh the app uses
MIN_IOS=14.0
SLICES="device simulator-arm64 simulator-x86_64"

work=$1
output=$PWD/$2
mkdir -p "$work"
cd "$work"
work=$PWD
jobs=$(sysctl -n hw.ncpu)

# Prints a group in the log of GitHub, and the end of the output of a command if it fails.
run() {
  local log="$work/logs/$1.log" status
  mkdir -p "$work/logs"
  echo "== $1"
  shift
  # Not in the condition of an `if`, because bash would ignore failed commands in functions then.
  set +e
  (
    set -e
    "$@"
  ) >"$log" 2>&1
  status=$?
  set -e
  if [ $status -ne 0 ]; then
    grep -nE "error:|Error |undefined|ld: " "$log" | head -40 || true
    tail -60 "$log"
    return 1
  fi
}

download() { # url sha256 directory
  curl -fsSL --retry 3 -o "$3.tar.gz" "$1"
  echo "$2  $3.tar.gz" | shasum -a 256 -c -
  mkdir -p "$3"
  tar -xzf "$3.tar.gz" -C "$3" --strip-components 1
}

checkout() { # repository commit directory
  git init -q "$3"
  git -C "$3" fetch -q --depth 1 "https://github.com/$1" "$2"
  git -C "$3" -c advice.detachedHead=false checkout -q FETCH_HEAD
}

arch_of() { [ "$1" = simulator-x86_64 ] && echo x86_64 || echo arm64; }
sdk_of() { [ "$1" = device ] && echo iphoneos || echo iphonesimulator; }
target_of() {
  [ "$1" = device ] && echo "arm64-apple-ios$MIN_IOS" ||
    echo "$(arch_of "$1")-apple-ios$MIN_IOS-simulator"
}
cc() { # slice arguments...
  local slice=$1
  shift
  xcrun -sdk "$(sdk_of "$slice")" clang -target "$(target_of "$slice")" "$@"
}

build_openssl() {
  local slice=$1 configuration version_flag=-mios-simulator-version-min
  case $slice in
    device) configuration=ios64-xcrun version_flag=-miphoneos-version-min ;;
    simulator-arm64) configuration=iossimulator-arm64-xcrun ;;
    simulator-x86_64) configuration=iossimulator-x86_64-xcrun ;;
  esac
  mkdir -p "build/openssl-$slice"
  cd "build/openssl-$slice"
  # no-module also builds the ciphers of old SSH keys into the library instead of a plug-in.
  "$work/openssl/Configure" "$configuration" no-shared no-module no-tests no-apps no-docs \
    --prefix="$work/install/$slice" --openssldir=/usr/local/ssl "$version_flag=$MIN_IOS"
  make -j"$jobs"
  make install_dev
}

cmake_build() { # source name slice arguments...
  local source=$1 name=$2 slice=$3
  shift 3
  cmake -S "$source" -B "build/$name-$slice" \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_OSX_ARCHITECTURES="$(arch_of "$slice")" \
    -DCMAKE_OSX_SYSROOT="$(xcrun -sdk "$(sdk_of "$slice")" --show-sdk-path)" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_IOS \
    -DCMAKE_INSTALL_PREFIX="$work/install/$slice" -DCMAKE_INSTALL_LIBDIR=lib \
    -DOPENSSL_ROOT_DIR="$work/install/$slice" \
    -DOPENSSL_INCLUDE_DIR="$work/install/$slice/include" \
    -DOPENSSL_CRYPTO_LIBRARY="$work/install/$slice/lib/libcrypto.a" \
    -DOPENSSL_SSL_LIBRARY="$work/install/$slice/lib/libssl.a" \
    -DPKG_CONFIG_EXECUTABLE=/usr/bin/false "$@"
  cmake --build "build/$name-$slice" --target install --parallel "$jobs"
}

build_libssh2() {
  cmake_build libssh2 libssh2 "$1" -DCRYPTO_BACKEND=OpenSSL -DENABLE_ZLIB_COMPRESSION=ON \
    -DBUILD_STATIC_LIBS=ON -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF
}

# HTTPS uses the system (Secure Transport) as before. Only SSH uses OpenSSL.
build_libgit2() {
  local prefix="$work/install/$1"
  cmake_build libgit2 libgit2 "$1" -DBUILD_CLAR=NO -DUSE_HTTPS=SecureTransport \
    -DREGEX_BACKEND=builtin -DUSE_SSH=ON \
    -DLIBSSH2_INCLUDE_DIR="$prefix/include" -DLIBSSH2_LIBRARY="$prefix/lib/libssh2.a" \
    -DHAVE_LIBSSH2_MEMORY_CREDENTIALS=YES
}

info_plist() { # name slice directory
  local platform=iPhoneOS
  [ "$2" = device ] || platform=iPhoneSimulator
  cat >"$3/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$1</string>
  <key>CFBundleIdentifier</key><string>de.futural.codeapp.$1</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$1</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
  <key>MinimumOSVersion</key><string>$MIN_IOS</string>
</dict>
</plist>
PLIST
  plutil -convert binary1 "$3/Info.plist"
}

# Creates frameworks/<kind>/<slice>/<name>.framework with the given headers.
framework() { # kind name slice headers...
  local name=$2 slice=$3 directory="$work/frameworks/$1/$3/$2.framework"
  shift 3
  mkdir -p "$directory/Headers"
  cp -R "$@" "$directory/Headers/"
  info_plist "$name" "$slice" "$directory"
}

build_frameworks() {
  local slice=$1 prefix="$work/install/$1" kind
  local lib="$prefix/lib" dynamic="$work/frameworks/dynamic/$1" static="$work/frameworks/static/$1"
  for kind in dynamic static; do
    framework $kind openssl "$slice" "$prefix/include/openssl/."
    framework $kind libssh2 "$slice" "$prefix"/include/libssh2*.h
  done
  cp "$lib/libssh2.a" "$static/libssh2.framework/libssh2"
  libtool -static -o "$static/openssl.framework/openssl" "$lib/libcrypto.a" "$lib/libssl.a"

  cc "$slice" -dynamiclib -o "$dynamic/openssl.framework/openssl" \
    -install_name @rpath/openssl.framework/openssl \
    -Wl,-force_load,"$lib/libcrypto.a" -Wl,-force_load,"$lib/libssl.a"
  cc "$slice" -dynamiclib -o "$dynamic/libssh2.framework/libssh2" \
    -install_name @rpath/libssh2.framework/libssh2 \
    -Wl,-force_load,"$lib/libssh2.a" -F"$dynamic" -framework openssl -lz

  # NMSSH.h includes libssh2.h, which the app gets from the headers of Clibgit2.
  local nmssh="$dynamic/NMSSH.framework"
  mkdir -p "$nmssh/Headers" "$nmssh/Modules"
  info_plist NMSSH "$slice" "$nmssh"
  local header
  for header in NMSSH NMSSHSession NMSSHChannel NMSFTP NMSFTPFile NMSSHConfig NMSSHHostConfig \
    NMSSHLogger NMSSHSessionDelegate NMSSHChannelDelegate NMSSHSocketDelegate; do
    cp "$(find nmssh/NMSSH -name "$header.h")" "$nmssh/Headers/"
  done
  printf 'framework module NMSSH {\n  umbrella header "NMSSH.h"\n\n  export *\n  module * { export * }\n}\n' \
    >"$nmssh/Modules/module.modulemap"
  cc "$slice" -dynamiclib -O2 -fobjc-arc -o "$nmssh/NMSSH" \
    -install_name @rpath/NMSSH.framework/NMSSH \
    -include Foundation/Foundation.h -Inmssh/NMSSH -Inmssh/NMSSH/Config \
    -Inmssh/NMSSH/Protocols -I"$prefix/include" \
    $(find nmssh/NMSSH -name "*.m") \
    -Wl,-load_hidden,"$lib/libssh2.a" -Wl,-load_hidden,"$lib/libcrypto.a" \
    -Wl,-dead_strip -framework Foundation -framework CFNetwork -lz
}

# Joins the two simulator slices, because an xcframework has one framework for both.
simulator_framework() { # kind name
  local root="$work/frameworks/$1"
  mkdir -p "$root/simulator"
  rm -rf "$root/simulator/$2.framework"
  cp -R "$root/simulator-arm64/$2.framework" "$root/simulator/"
  lipo -create "$root"/simulator-{arm64,x86_64}/"$2.framework/$2" \
    -output "$root/simulator/$2.framework/$2"
}

xcframework() { # output device-framework simulator-framework
  rm -rf "$1"
  xcodebuild -create-xcframework -framework "$2" -framework "$3" -output "$1"
}

# Builds a command of ios_system (curl or ssh) with its Xcode project.
build_command() { # project-directory scheme sdk
  # Newer compilers treat these warnings as errors, which the old sources predate.
  # The configuration of ssh predates that OpenSSL has EVP_PKEY_get0_RSA.
  local platform=iOS
  [ "$3" = iphoneos ] || platform="iOS Simulator"
  xcodebuild build -project "$1/ios_system.xcodeproj" -scheme "$2" -configuration Release \
    -destination "generic/platform=$platform" -derivedDataPath "build/$2" ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO SUPPORTS_MACCATALYST=NO IPHONEOS_DEPLOYMENT_TARGET=$MIN_IOS \
    'OTHER_CFLAGS=$(inherited) -Wno-error=incompatible-function-pointer-types -Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=int-conversion -Wno-deprecated-declarations -DHAVE_EVP_PKEY_GET0_RSA=1'
}

download "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" "$OPENSSL_SHA256" openssl
download "https://github.com/libssh2/libssh2/releases/download/libssh2-$LIBSSH2_VERSION/libssh2-$LIBSSH2_VERSION.tar.gz" "$LIBSSH2_SHA256" libssh2
download "https://github.com/libgit2/libgit2/archive/refs/tags/v$LIBGIT2_VERSION.tar.gz" "$LIBGIT2_SHA256" libgit2
checkout thebaselab/NMSSH "$NMSSH_COMMIT" nmssh
checkout holzschu/ios_system "$CURL_COMMIT" curl-project
checkout holzschu/ios_system "$SSH_COMMIT" ssh-project

for slice in $SLICES; do
  # Not built again if it was restored from the cache of an earlier run.
  [ -f "install/$slice/lib/libcrypto.a" ] || run "openssl-$slice" build_openssl "$slice"
  run "libssh2-$slice" build_libssh2 "$slice"
  run "libgit2-$slice" build_libgit2 "$slice"
  run "frameworks-$slice" build_frameworks "$slice"
done

mkdir -p out
for kind in dynamic static; do
  for name in openssl libssh2; do simulator_framework $kind $name; done
done
simulator_framework dynamic NMSSH
for name in openssl libssh2 NMSSH; do
  run "xcframework-$name" xcframework "out/$name.xcframework" \
    "frameworks/dynamic/device/$name.framework" "frameworks/dynamic/simulator/$name.framework"
done

# The projects expect the libraries where Swift Package Manager would put them. As before, curl
# shares openssl.framework with the app, and ssh contains its own copy.
for name in openssl libssh2; do
  mkdir -p "curl-project/xcfs/.build/artifacts/xcfs/$name" ssh-project/xcfs/.build/artifacts/xcfs
  cp -R "out/$name.xcframework" "curl-project/xcfs/.build/artifacts/xcfs/$name/"
  run "xcframework-static-$name" xcframework \
    "ssh-project/xcfs/.build/artifacts/xcfs/$name.xcframework" \
    "frameworks/static/device/$name.framework" "frameworks/static/simulator/$name.framework"
done
for sdk in iphoneos iphonesimulator; do
  run "curl-$sdk" build_command curl-project curl_ios $sdk
  run "ssh-$sdk" build_command ssh-project ssh_cmd $sdk
done
for name in curl_ios ssh_cmd; do
  products="build/$name/Build/Products"
  run "xcframework-$name" xcframework "out/$name.xcframework" \
    "$products/Release-iphoneos/$name.framework" "$products/Release-iphonesimulator/$name.framework"
done

# One static library with libgit2 and what it needs, with the module map for SwiftGit2.
cat >module.modulemap <<'MODULEMAP'
module Clibgit2 {
	umbrella header "git2.h"

	export *
	module * { export * }

	// Exclude headers intended only for Microsoft compilers
	exclude header "git2/inttypes.h"
	exclude header "git2/stdint.h"

	// Explicit modules for headers not included in the umbrella header:
	explicit module cred_helpers {
		header "git2/cred_helpers.h"

		export *
	}

	explicit module trace {
		header "git2/trace.h"

		export *
	}

	// Explicit module for the "sys" headers:
	explicit module sys {
		umbrella "git2/sys"

		export *
		module * { export * }
	}
}
MODULEMAP
for slice in $SLICES; do
  libtool -static -o "install/$slice/libgit2.a" "install/$slice"/lib/lib{git2,ssh2,crypto}.a
done
mkdir -p libgit2-simulator libgit2-headers
lipo -create install/simulator-{arm64,x86_64}/libgit2.a -output libgit2-simulator/libgit2.a
cp -R install/device/include/{git2,git2.h,libssh2.h,libssh2_publickey.h,libssh2_sftp.h} module.modulemap libgit2-headers/
rm -rf out/Clibgit2.xcframework
run xcframework-Clibgit2 xcodebuild -create-xcframework \
  -library install/device/libgit2.a -headers libgit2-headers \
  -library libgit2-simulator/libgit2.a -headers libgit2-headers -output out/Clibgit2.xcframework

echo "== check"
for name in openssl libssh2 NMSSH curl_ios ssh_cmd Clibgit2; do
  library=$(find "out/$name.xcframework/ios-arm64" -type f \( -name "$name" -o -name "libgit2.a" \) | head -1)
  versions=$(strings -a "$library" | grep -oE "^(OpenSSL [0-9]+\.[0-9]+\.[0-9]+ .*|SSH-2.0-libssh2_[0-9.]+|8\.1\.2)$" | sort -u | tr '\n' ' ' || true)
  echo "$name: $(lipo -archs out/$name.xcframework/*simulator/{$name.framework/$name,libgit2.a} 2>/dev/null) | $versions"
  if strings -a "$library" | grep -E "^OpenSSL [0-9]+\.[0-9]+\.[0-9]+" | grep -v "^OpenSSL $OPENSSL_VERSION "; then
    echo "$name contains another version of OpenSSL" >&2
    exit 1
  fi
done
# Xcode does this with every file in the frameworks when it builds the app for a device. It fails for
# debug symbols (dSYM).
for name in openssl libssh2 NMSSH curl_ios ssh_cmd; do
  find "out/$name.xcframework/ios-arm64/$name.framework" -type f | while read -r file; do
    if file -b "$file" | grep -q Mach-O; then
      xcrun bitcode_strip "$file" -r -o stripped
    fi
  done
done
if find out -name "*.dSYM" | grep .; then
  echo "The frameworks must not contain debug symbols" >&2
  exit 1
fi
nm -gU out/ssh_cmd.xcframework/ios-arm64/ssh_cmd.framework/ssh_cmd | grep -E " _(ssh|sshkeygen)_main$"
nm -gU out/curl_ios.xcframework/ios-arm64/curl_ios.framework/curl_ios | grep -E " _curl_main$"

cp openssl/LICENSE.txt out/LICENSE-openssl.txt
cp libssh2/COPYING out/LICENSE-libssh2.txt
cp libgit2/COPYING out/LICENSE-libgit2.txt
rm -f "$output"
(cd out && zip -qry "$output" .)
shasum -a 256 "$output"

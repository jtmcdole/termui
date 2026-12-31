# Builds Flutter's Linux x86_64 profile engine from source with full DWARF
# debug symbols (`--no-stripped`, `doStrip = false`) and overlays the resulting
# `libflutter_linux_gtk.so`, `gen_snapshot`, and `flutter_linux/` headers onto
# nixpkgs' matching Flutter SDK.
#
# Upstream does not publish unstripped desktop engine symbols
# (https://github.com/flutter/flutter/issues/198344).
{
  lib,
  stdenv,
  runCommand,
  writeText,
  writeShellScriptBin,
  symlinkJoin,
  fetchgit,
  fetchurl,
  makeWrapper,
  lndir,
  flutter,
  bash,
  cacert,
  clang,
  curlMinimal,
  gitMinimal,
  gn,
  llvmPackages,
  ninja,
  patchelf,
  pkg-config,
  python3,
  at-spi2-atk,
  cairo,
  freetype,
  gdk-pixbuf,
  glib,
  gtk3,
  harfbuzz,
  libepoxy,
  libglvnd,
  libx11,
  libxcb,
  libxcursor,
  libxext,
  libxfixes,
  libxi,
  libxinerama,
  libxrandr,
  libxrender,
  libxxf86vm,
  pango,
  wayland,
  xorgproto,
  zlib,
  # Update this hash whenever nixpkgs bumps `flutter.engineVersion`.
  engineSourceHash ? "sha256-uXDM5euW+elCM8HwyEQ2gRNjMGcfXRP6Vc9ikDwDZhk=",
}:

assert lib.assertMsg (
  stdenv.hostPlatform.system == "x86_64-linux"
) "flutter.nix only supports x86_64-linux";

let
  version = flutter.version;
  engineVersion = flutter.engineVersion;
  dart = flutter.dart;
  dartSdkVersion = dart.version;

  depotTools = fetchgit {
    url = "https://chromium.googlesource.com/chromium/tools/depot_tools.git";
    rev = "4be4e4628e093c4ad50210db5dcfa05a88280bda";
    hash = "sha256-OcqlbkciC0J8ShQqI5lMK/TeqNr9AkCjjckfmfIBvWA=";
  };

  cipdUnwrapped =
    runCommand "cipd-7120a6a5"
      {
        src = fetchurl {
          name = "cipd-7120a6a5-unwrapped";
          url = "https://chrome-infra-packages.appspot.com/client?platform=linux-amd64&version=git_revision:7120a6a515089a3ff5d1f61ff4ee17750dc038af";
          hash = "sha256-rxpI+HqfZiOYvzyyQ9P93s70feDmrLgbm4Xh3o88LwQ=";
        };
        strictDeps = true;
      }
      ''
        mkdir --parents $out/bin
        install --mode=0755 $src $out/bin/cipd
      '';

  cipd = writeShellScriptBin "cipd" ''
    params=$@

    if [[ "$1" == "ensure" ]]; then
      shift 1
      params="ensure"

      while [ "$#" -ne 0 ]; do
        if [[ "$1" == "-ensure-file" ]]; then
          ensureFile="$2"
          shift 2
          params="$params -ensure-file $ensureFile"

          sed -i 's/''${platform}/linux-amd64/g' "$ensureFile"
          if grep -q flutter/java/openjdk "$ensureFile"; then
            sed -i '/src\/flutter\/third_party\/java\/openjdk/,+2 d' "$ensureFile"
          fi
        else
          params="$params $1"
          shift 1
        fi
      done
    fi

    exec ${cipdUnwrapped}/bin/cipd $params
  '';

  vpython =
    runCommand "vpython3"
      {
        strictDeps = true;
      }
      ''
        mkdir --parents $out/bin
        ln --symbolic ${python3}/bin/python $out/bin/vpython3
      '';

  gclientFile = writeText "flutter-${engineVersion}.gclient" ''
    solutions = [{
      "managed": False,
      "name": ".",
      "url": "https://github.com/flutter/flutter.git@${engineVersion}",
      "custom_vars": {
        "download_fuchsia_deps": False,
        "download_android_deps": False,
        "download_windows_deps": False,
        "download_linux_deps": True,
        "download_emsdk": False,
        "download_esbuild": False,
        "download_dart_sdk": False,
        "setup_githooks": False,
        "host_cpu": "x64",
        "host_os": "linux",
      },
    }]

    target_os_only = True
    target_os = ["linux"]

    target_cpu_only = True
    target_cpu = ["x64"]
  '';

  engineSource =
    runCommand "flutter-engine-source-${version}-x86_64-linux"
      {
        pname = "flutter-engine-source";
        inherit version;

        nativeBuildInputs = [
          curlMinimal
          pkg-config
          gitMinimal
          cipd
          (python3.withPackages (
            ps: with ps; [
              httplib2
              six
            ]
          ))
        ];

        env = {
          NIX_SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
          GIT_SSL_CAINFO = "${cacert}/etc/ssl/certs/ca-bundle.crt";
          SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
          DEPOT_TOOLS_UPDATE = "0";
          DEPOT_TOOLS_COLLECT_METRICS = "0";
          PYTHONDONTWRITEBYTECODE = "1";
        };

        outputHashAlgo = "sha256";
        outputHashMode = "recursive";
        outputHash = engineSourceHash;
      }
      ''
        export HOME="$TMPDIR"
        export XDG_CONFIG_HOME="$TMPDIR/.config"
        mkdir --parents flutter
        cp ${gclientFile} flutter/.gclient
        cd flutter
        export PATH="$PATH:${depotTools}"
        python3 ${depotTools}/gclient.py sync --no-history --shallow --nohooks -j "$NIX_BUILD_CORES"
        mv engine "$out"

        find "$out" -name '.git' -exec rm --recursive --force {} + || true
        rm --recursive --force \
          "$out/src/flutter/buildtools" \
          "$out/src/flutter/prebuilts" \
          "$out/src/flutter/third_party/gn/.versions" \
          "$out/src/flutter/third_party/dart/tools/sdks/dart-sdk"
      '';

  llvm = symlinkJoin {
    name = "flutter-engine-llvm";
    paths = [
      clang
      llvmPackages.llvm
      llvmPackages.lld
    ];
  };

  sysroot = symlinkJoin {
    name = "flutter-engine-sysroot-${version}";
    paths =
      lib.flatten (
        map (dep: lib.optionals (lib.isDerivation dep) ([ dep ] ++ map (output: dep.${output}) dep.outputs))
          [
            gtk3
            wayland
            libepoxy
            libglvnd
            freetype
            at-spi2-atk
            glib
            gdk-pixbuf
            harfbuzz
            pango
            cairo
            libxcb
            libx11
            libxcursor
            libxrandr
            libxrender
            libxinerama
            libxi
            libxext
            libxfixes
            libxxf86vm
            xorgproto
            zlib
          ]
      )
      ++ [
        stdenv.cc.libc_dev
        stdenv.cc.libc_lib
      ];

    # Flutter's GN build expects sysroot paths to resolve relative to `$out`.
    postBuild = ''
      mkdir --parents "$(dirname "$(dirname "$out/$out")")"
      ln --symbolic "$(dirname "$out")" "$out/$(dirname "$out")"
    '';
  };

  chromiumPkgConfigPy = fetchurl {
    url = "https://raw.githubusercontent.com/chromium/chromium/631a813125b886a52274653144019fd1681a0e97/build/config/linux/pkg-config.py";
    hash = "sha256-9coRpgCewlkFXSGrMVkudaZUll0IFc9jDRBP+2PloOI=";
  };

  engineProfile = stdenv.mkDerivation (finalAttrs: {
    pname = "flutter-engine-profile-symbols";
    inherit version;
    src = engineSource;

    setOutputFlags = false;
    dontStrip = true;
    doStrip = false;
    dontPatch = true;
    doCheck = false;

    NIX_CFLAGS_COMPILE = [
      "-I${sysroot}/include"
      "-fno-omit-frame-pointer"
      "-Wno-error"
      "-Wno-absolute-value"
      "-Wno-implicit-float-conversion"
    ];

    nativeBuildInputs = [
      (python3.withPackages (
        ps: with ps; [
          pyyaml
        ]
      ))
      vpython
      gitMinimal
      pkg-config
      ninja
      dart
      patchelf
      llvmPackages.llvm
    ]
    ++ lib.optionals (stdenv.cc.libc ? bin) [ stdenv.cc.libc.bin ];

    buildInputs = [
      gtk3
      libepoxy
      at-spi2-atk
      glib
    ];

    postUnpack = ''
      export HOME="$TMPDIR"
      chmod +w .
      mkdir --parents bin/internal
      cat > bin/internal/content_aware_hash.sh <<EOF
      #!${lib.getExe bash}
      echo ${engineVersion}
      EOF
      chmod +x bin/internal/content_aware_hash.sh

      pushd "${finalAttrs.src.name}"

      cp ${chromiumPkgConfigPy} src/build/config/linux/pkg-config.py

      mkdir --parents src/flutter/buildtools/linux-x64 src/buildtools/linux-x64
      ln --symbolic ${llvm} src/flutter/buildtools/linux-x64/clang
      ln --symbolic ${llvm} src/buildtools/linux-x64/clang

      mkdir --parents src/flutter/third_party/dart/tools/sdks
      ln --symbolic ${dart} src/flutter/third_party/dart/tools/sdks/dart-sdk

      mkdir --parents src/flutter/third_party/gn
      ln --symbolic --force ${lib.getExe gn} src/flutter/third_party/gn/gn

      for dir in flutter/third_party/dart flutter . flutter/third_party/skia; do
        pushd "src/$dir"
        rm --recursive --force .git
        git init --quiet
        git add .
        git config user.name "nobody"
        git config user.email "nobody@local.host"
        git commit --all --message="$dir" --quiet
        popd
      done

      dart src/flutter/third_party/dart/tools/generate_package_config.dart
      echo "${dartSdkVersion}" > src/flutter/third_party/dart/sdk/version
      python3 src/flutter/third_party/dart/tools/generate_sdk_version_file.py
      rm --recursive --force src/third_party/angle/.git
      python3 src/flutter/tools/pub_get_offline.py

      # Compatibility fixes for modern glibc / glib headers and Nix's libgcc-based clang.
      substituteInPlace src/build/config/compiler/BUILD.gn \
        --replace-fail \
          '"--unwindlib=libunwind"' \
          '"--unwindlib=libgcc"'
      substituteInPlace src/flutter/third_party/dart/runtime/bin/process_linux.cc \
        --replace-fail \
          "(unsigned int first, unsigned int last, int flags)" \
          "(unsigned int first, unsigned int last, int flags) noexcept(true)"
      substituteInPlace src/flutter/shell/platform/linux/fl_view_accessible.cc \
        --replace-fail \
          "// Workaround missing C code compatibility in ATK header." \
          "#include <glib.h>"
      # Pango >= 1.57 defines G_DEFINE_AUTOPTR_CLEANUP_FUNC(PangoContext, ...).
      substituteInPlace src/flutter/shell/platform/linux/fl_accessible_text_field.cc \
        --replace-fail \
          "G_DEFINE_AUTOPTR_CLEANUP_FUNC(PangoContext, g_object_unref)" \
          ""

      popd
    '';

    configurePhase = ''
      runHook preConfigure

      # `BUILDCONFIG.gn` defaults `symbol_level = 0` (`-g0`) on Linux non-debug
      # builds even when `--no-stripped` is set, so force `symbol_level=2` (`-g2`).
      export PYTHONPATH="$PWD/src/build"
      python3 ./src/flutter/tools/gn \
        --runtime-mode profile \
        --enable-fontconfig \
        --prebuilt-dart-sdk \
        --no-lto \
        --no-goma \
        --no-rbe \
        --no-stripped \
        --no-enable-unittests \
        --no-dart-version-git-info \
        --gn-args symbol_level=2 \
        --target-sysroot ${sysroot} \
        --out-dir "$NIX_BUILD_TOP/build" \
        --target-dir host_profile \
        --target-triple x86_64-unknown-linux-gnu

      runHook postConfigure
    '';

    buildPhase = ''
      runHook preBuild

      export TERM=dumb
      ninja -C "$NIX_BUILD_TOP/build/out/host_profile" -j"$NIX_BUILD_CORES" \
        flutter/shell/platform/linux:flutter_linux_gtk \
        flutter/shell/platform/linux:publish_headers_linux \
        flutter/third_party/dart/runtime/bin:gen_snapshot

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      outProfile="$out/linux-x64-profile"
      mkdir --parents "$outProfile/flutter_linux"
      cp --archive "$NIX_BUILD_TOP/build/out/host_profile/libflutter_linux_gtk.so" "$outProfile/"
      cp --archive "$NIX_BUILD_TOP/build/out/host_profile/gen_snapshot" "$outProfile/"
      cp --archive "$NIX_BUILD_TOP/build/out/host_profile/flutter_linux/." "$outProfile/flutter_linux/"

      # Fail the build if DWARF debug info was not preserved in libflutter_linux_gtk.so.
      llvm-readelf -S "$outProfile/libflutter_linux_gtk.so" | grep -q '\.debug_info'

      runHook postInstall
    '';
  });

  flutterWithProfileSymbols =
    runCommand "flutter-${version}-profile-symbols"
      {
        nativeBuildInputs = [
          lndir
          makeWrapper
        ];
        dontStrip = true;
        passthru = flutter.passthru // {
          inherit (flutter) version engineVersion dart;
          engine = engineProfile;
          inherit engineSource;
        };
      }
      ''
        mkdir --parents "$out"
        lndir -silent "${flutter}" "$out"

        # Replace the prebuilt stripped profile engine artifacts with our
        # source-built unstripped DWARF build.
        profileDir="$out/bin/cache/artifacts/engine/linux-x64-profile"
        rm --recursive --force \
          "$profileDir/libflutter_linux_gtk.so" \
          "$profileDir/gen_snapshot" \
          "$profileDir/flutter_linux"
        ln --symbolic "${engineProfile}/linux-x64-profile/libflutter_linux_gtk.so" "$profileDir/libflutter_linux_gtk.so"
        ln --symbolic "${engineProfile}/linux-x64-profile/gen_snapshot" "$profileDir/gen_snapshot"
        ln --symbolic "${engineProfile}/linux-x64-profile/flutter_linux" "$profileDir/flutter_linux"

        # Point FLUTTER_ROOT at this overlaid SDK so flutter build/run --profile
        # picks up the symbolicated linux-x64-profile artifacts automatically.
        rm --force "$out/bin/flutter"
        makeWrapper "${flutter}/bin/flutter" "$out/bin/flutter" \
          --set FLUTTER_ROOT "$out"
      '';
in
flutterWithProfileSymbols
